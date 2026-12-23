#!/usr/bin/env python3
"""Régénère Packages/BluetoothAnalyzer/Registry.swift depuis les « Assigned Numbers » publics du Bluetooth SIG."""
import pathlib, re, sys, urllib.request
BASE = "https://bitbucket.org/bluetooth-SIG/public/raw/main/assigned_numbers/"
SUFFIX = re.compile(r"[\s,]+(inc|incorporated|ltd|limited|llc|gmbh|co|corp|corporation|company|s\.?a\.?s?|b\.?v|ab|a/s|as|oy|ag|kg|pty|plc|s\.?r\.?l|k\.?k|sp\.? z ?o\.?o)\.?$", re.I)

def short(name):
    name = " ".join(name.split())
    while (cut := SUFFIX.sub("", name).rstrip(" ,.&")) and cut != name and len(cut) > 1:
        name = cut
    return name

def rows(path, key):
    text = urllib.request.urlopen(BASE + path, timeout=60).read().decode()
    found = re.findall(rf"- {key}: 0x([0-9A-Fa-f]{{4}})\s+name: (.+)", text)
    if len(found) < 100: sys.exit(f"format inattendu : {path}")
    clean = lambda n: n[1:-1].replace("''", "'") if n[0] == n[-1] == "'" else n.strip('"')
    return "\n".join(f"{c.upper()}\t{short(clean(n.strip()))}" for c, n in sorted(found))

out = pathlib.Path(__file__).parent.parent / "Packages/BluetoothAnalyzer/Registry.swift"
out.write_text(f'''// Fichier généré par Scripts/update-bluetooth-registry.py. Source : Assigned Numbers publics du Bluetooth SIG.
// Une seule chaîne par table : compilation rapide, analyse au premier usage.
enum BLERegistry {{
    static let companies = parse(companyTable)
    /// Services 16 bits réservés à un membre du SIG : ils révèlent la marque quand rien d'autre n'est annoncé.
    static let members = parse(memberTable)
    private static func parse(_ table: String) -> [UInt16: String] {{
        table.split(separator: "\\n").reduce(into: [:]) {{ out, line in
            if let code = UInt16(line.prefix(4), radix: 16) {{ out[code] = String(line.dropFirst(5)) }}
        }}
    }}
    private static let companyTable = #"""
{rows("company_identifiers/company_identifiers.yaml", "value")}
"""#
    private static let memberTable = #"""
{rows("uuids/member_uuids.yaml", "uuid")}
"""#
}}
''')
