#!/usr/bin/env python3
"""Vérifie que chaque fonction asynchrone d'une app compilée tient dans la mémoire réservée pour elle.

Le compilateur de Xcode 26.6 réserve parfois trop peu : la fonction écrit alors sur la case voisine et l'app se ferme,
souvent bien plus tard et ailleurs. Rien ne le signale à la compilation. Ici on compare, dans le code machine arm64,
la place annoncée (l'enregistrement « Tu » de la fonction) et la plus lointaine écriture dans son propre cadre.

    python3 -I Scripts/async-frames.py CyberWatch.app/CyberWatch …

Sort avec le code 1 si une écriture déborde.
"""
import bisect
import re
import shutil
import struct
import subprocess
import sys

ARM64 = 0x0100000C


def tool(name):
    if shutil.which(name):
        return [name]
    return ["xcrun", name]


def output(*command):
    return subprocess.run(command, capture_output=True, text=True, check=True).stdout


class Binary:
    def __init__(self, path):
        self.path, data = path, open(path, "rb").read()
        self.offset = self.slice(data)
        self.data = data[self.offset:]
        if struct.unpack_from("<II", self.data) != (0xFEEDFACF, ARM64):
            raise ValueError("pas de code arm64")
        self.base, self.sections, self.starts = 0, [], []
        at, first, size = 32, 0, 0
        for _ in range(struct.unpack_from("<I", self.data, 16)[0]):
            kind, length = struct.unpack_from("<II", self.data, at)
            if kind == 0x19:
                if self.data[at + 8:at + 24].rstrip(b"\0") == b"__TEXT":
                    self.base = struct.unpack_from("<Q", self.data, at + 24)[0]
                for i in range(struct.unpack_from("<I", self.data, at + 64)[0]):
                    q = at + 72 + 80 * i
                    names = [self.data[q + k:q + k + 16].rstrip(b"\0").decode() for k in (0, 16)]
                    self.sections.append((*names, *struct.unpack_from("<QQI", self.data, q + 32)))
            if kind == 0x26:
                first, size = struct.unpack_from("<II", self.data, at + 8)
            at += length
        self.read_starts(first, first + size)
        self.sizes = self.read_sizes()

    @staticmethod
    def slice(data):
        """Début de la partie arm64 d'un fichier à plusieurs processeurs."""
        if struct.unpack_from(">I", data)[0] != 0xCAFEBABE:
            return 0
        for i in range(struct.unpack_from(">I", data, 4)[0]):
            cpu, _, offset, _, _ = struct.unpack_from(">IIIII", data, 8 + 20 * i)
            if cpu == ARM64:
                return offset
        raise ValueError("pas de code arm64")

    def read_starts(self, at, end):
        address = self.base
        while at < end:
            step = shift = 0
            while True:
                byte = self.data[at]
                at += 1
                step |= (byte & 127) << shift
                shift += 7
                if byte < 128:
                    break
            if step == 0:
                break
            address += step
            self.starts.append(address)
        self.starts.sort()

    def read_sizes(self):
        """Fonctions asynchrones et place réservée : une adresse relative suivie d'une taille."""
        known, sizes = set(self.starts), {}
        for name, segment, address, size, offset in self.sections:
            if (segment, name) != ("__TEXT", "__const"):
                continue
            for q in range(0, size - 7, 4):
                relative, room = struct.unpack_from("<iI", self.data, offset + q)
                target = address + q + relative
                if target in known and 16 <= room < 200_000 and room % 8 == 0:
                    sizes[target] = max(room, sizes.get(target, 0))
        return sizes

    def code(self):
        lines, names = {}, {}
        for line in output(*tool("llvm-objdump"), "-d", "--arch-name=arm64" if self.offset else "--no-show-raw-insn", "--no-show-raw-insn", self.path).splitlines():
            m = re.match(r"\s*([0-9a-f]+):\s+([a-z][\w.]*)\s*(.*)", line)
            if m:
                lines[int(m[1], 16)] = (m[2], re.split(r"\s*(?:;|//|<)", m[3])[0].strip())
                continue
            m = re.match(r"([0-9a-f]+) <(.+)>:", line)
            if m:
                names[int(m[1], 16)] = m[2]
        return lines, names


WIDTH = {"x": 8, "w": 4, "q": 16, "d": 8, "s": 4, "h": 2, "b": 1}
MEMORY = re.compile(r"\[(\w+)(?:, #(-?0x[0-9a-f]+|-?\d+))?\](!?)(?:, #(-?0x[0-9a-f]+|-?\d+))?")
KEPT = {f"x{i}" for i in range(19, 30)}


def big(register):
    return "x" + register[1:] if register[0] == "w" else register


class Function:
    """Suit dans une fonction les registres qui pointent dans son cadre asynchrone."""

    def __init__(self, binary, lines, start):
        i = bisect.bisect_right(binary.starts, start)
        end = binary.starts[i] if i < len(binary.starts) else start + 4
        self.body = [(a, *lines[a]) for a in range(start, end, 4) if a in lines]
        self.start, self.known, self.links, self.farthest = start, set(binary.starts), set(), (0, 0)

    def owns_frame(self, is_entry):
        """Une reprise après un appel reçoit le cadre de la fonction appelée, et lit le sien dedans."""
        if is_entry:
            return True
        for _, op, args in self.body[:16]:
            if op == "ldr" and re.fullmatch(r"x\d+, \[x22\]", args):
                return False
            if op.startswith("st") and "[x22" in args:
                return True
        return True

    def run(self, is_entry):
        first = {"x22": ("frame", 0)} if self.owns_frame(is_entry) else {"x22": ("callee", 0)}
        at = {a: i for i, (a, _, _) in enumerate(self.body)}
        states, todo = {0: first}, [0]
        while todo:
            i = todo.pop()
            state = dict(states[i])
            while i < len(self.body):
                address, op, args = self.body[i]
                follows = self.step(address, op, args, state)
                jump = re.search(r"0x([0-9a-f]+)$", args) if op[0] == "b" and op not in ("bl", "blr", "br", "bic", "bfi", "bfxil") or op[:2] in ("cb", "tb") else None
                if jump and int(jump[1], 16) in at:
                    self.merge(states, todo, at[int(jump[1], 16)], state)
                if not follows:
                    break
                i += 1
                if i in states:
                    self.merge(states, todo, i, state)
                    break
        return self

    @staticmethod
    def merge(states, todo, i, state):
        old = states.get(i)
        new = dict(state) if old is None else {k: v for k, v in old.items() if state.get(k) == v}
        if new != old:
            states[i] = new
            todo.append(i)

    def step(self, address, op, args, state):
        if op in ("b", "br", "ret", "brk", "udf"):
            return False
        if op in ("bl", "blr"):
            for k in [k for k in state if k[0] == "x" and k not in KEPT]:
                del state[k]
            return True
        parts = [p.strip() for p in args.split(",")]
        m = MEMORY.search(args)
        if m and op[:2] in ("st", "ld"):
            self.access(address, op, args, m, state)
            return True
        target = big(parts[0]) if re.fullmatch(r"[xw]\d+", parts[0]) else None
        value = None
        if op == "adrp" and (n := re.search(r"0x([0-9a-f]+)", args)):
            value = ("page", int(n[1], 16))
        elif op in ("add", "sub") and len(parts) >= 3 and (n := re.fullmatch(r"#(0x[0-9a-f]+|\d+)", parts[2])) and parts[1] in state:
            k = int(n[1], 0) << (12 if "lsl #12" in args else 0)
            kind, base = state[parts[1]]
            value = (kind, base + (k if op == "add" else -k))
            if kind == "page" and value[1] in self.known:
                self.links.add(value[1])
        elif op == "mov" and len(parts) == 2:
            value = state.get(parts[1])
        if target and op not in ("cmp", "cmn", "tst", "ccmp", "cbz", "cbnz", "tbz", "tbnz"):
            state.pop(target, None)
            if value:
                state[target] = value
        return True

    def access(self, address, op, args, m, state):
        base, offset = m[1], int(m[2] or "0", 0)
        registers = re.findall(r"\b([xwqdsbh]\d+|xzr|wzr)\b", args[:m.start()])
        kind, start = state.get(base, (None, 0))
        width = {"b": 1, "h": 2}.get(op[-1] if op[-1] in "bh" and op[:3] in ("str", "ldr", "stu", "ldu") else "", WIDTH[registers[0][0]] if registers else 0)
        if op.startswith("st"):
            if kind == "frame":
                self.farthest = max(self.farthest, (start + offset + width * len(registers), address))
            if base in ("x29", "sp") and len(registers) == 1:
                state.pop((base, offset), None)
                if registers[0] in state:
                    state[(base, offset)] = state[registers[0]]
        else:
            for i, r in enumerate(registers):
                value = None
                if kind == "callee" and start + offset + 8 * i == 0:
                    value = ("frame", 0)
                elif base in ("x29", "sp") and len(registers) == 1:
                    value = state.get((base, offset))
                state.pop(big(r), None)
                if value:
                    state[r] = value
        move = offset if m[3] else int(m[4], 0) if m[4] else 0
        if move and base in state:
            state[base] = (state[base][0], state[base][1] + move)


def check(path):
    binary = Binary(path)
    lines, names = binary.code()
    order = {a: i for i, a in enumerate(binary.starts)}
    wrong = []
    for entry, room in sorted(binary.sizes.items()):
        todo, seen, farthest = [entry], set(), (0, 0)
        while todo:
            start = todo.pop()
            if start in seen:
                continue
            seen.add(start)
            part = Function(binary, lines, start).run(start == entry)
            farthest = max(farthest, part.farthest)
            # Les morceaux d'une fonction asynchrone sont rangés juste après elle.
            todo += [a for a in part.links if a not in binary.sizes and 0 < order[a] - order[entry] < 200]
        if farthest[0] > (room + 15) // 16 * 16:
            wrong.append((names.get(entry, hex(entry)), room, *farthest))
    print(f"{path} : {len(binary.sizes)} fonctions asynchrones, {len(wrong)} débordent")
    for name, room, used, address in wrong:
        print(f"  {name}\n    réservé {room} octets, écrit jusqu'à {used} (instruction {address:#x})")
    return len(binary.sizes), len(wrong)


if __name__ == "__main__":
    results = [check(p) for p in sys.argv[1:]]
    if not results or any(count == 0 for count, _ in results):
        sys.exit("Aucune fonction asynchrone lue : le contrôle n'a rien vérifié.")
    sys.exit(1 if any(wrong for _, wrong in results) else 0)
