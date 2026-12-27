#!/bin/bash
# Le vrai code de connexion du labo (Packages/Lab/LabClient), avec les vraies règles réseau de l'app
# (NSAppTransportSecurity), sur un simulateur iPhone, face à un serveur TLS 1.3 qui se présente comme CYBER WATCH X :
# un certificat signé par une autorité privée, pour des adresses IP. iOS refuse cette autorité si l'app ne déclare pas
# ces adresses, même quand notre code vérifie l'empreinte : seul un vrai système Apple le montre.
# Usage, sur un Mac : Scripts/lab-tls-test.sh [autre Info.plist]
set -euo pipefail
cd "$(dirname "$0")/.."
plist=${1:-Apps/Config/iOS-Info.plist}; id=fr.cyberwatch.labtls
ssl=$(brew --prefix openssl@3)/bin/openssl
work=$(mktemp -d); app=$work/LabTLS.app; mkdir "$app"
# Tailscale, réseaux privés, adresse publique (réservée aux exemples) et IPv6 privée.
hosts4=(100.64.0.10 10.99.0.10 172.16.99.10 192.168.99.10 203.0.113.10); host6=fd00:c0de::10
trap 'kill $(jobs -p) 2>/dev/null || true; for h in "${hosts4[@]}"; do sudo ifconfig lo0 -alias "$h" 2>/dev/null || true; done; sudo ifconfig lo0 inet6 "$host6" delete 2>/dev/null || true; rm -rf "$work"' EXIT
for h in "${hosts4[@]}"; do sudo ifconfig lo0 alias "$h/32"; done
sudo ifconfig lo0 inet6 "$host6/128" alias

san=$(printf 'IP:%s,' "${hosts4[@]}")IP:$host6
authority() { # authority <nom>, comme backend/internal/agentca
  "$ssl" req -x509 -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$work/$1-ca.key" -out "$work/$1-ca.pem" -days 3650 -subj "/CN=CYBER WATCH X agent authority" \
    -addext basicConstraints=critical,CA:TRUE,pathlen:0 -addext keyUsage=critical,keyCertSign 2>/dev/null
  "$ssl" req -x509 -CA "$work/$1-ca.pem" -CAkey "$work/$1-ca.key" -newkey ec -pkeyopt ec_paramgen_curve:P-256 -nodes -keyout "$work/$1.key" -out "$work/$1.pem" -days 30 -subj "/CN=CYBER WATCH X" \
    -addext basicConstraints=critical,CA:FALSE -addext keyUsage=critical,digitalSignature -addext extendedKeyUsage=serverAuth -addext "subjectAltName=$san" 2>/dev/null
}
serve() { # serve <nom> <port>
  for family in -4 -6; do "$ssl" s_server $family -accept "$2" -tls1_3 -cert "$work/$1.pem" -key "$work/$1.key" -cert_chain "$work/$1-ca.pem" -www -quiet >/dev/null 2>&1 & done
}
authority right; authority stranger
serve right 18444; serve stranger 18445
mark=$("$ssl" x509 -in "$work/right-ca.pem" -outform DER | shasum -a 256 | cut -c1-64)

cat >"$work/Probe.swift" <<'S'
import SwiftUI

@main struct Probe: App {
    var body: some Scene { WindowGroup { Text("labo").task { await run() } } }

    func run() async {
        let mark = CommandLine.arguments[1]
        var failures = 0
        var said = ""
        func say(_ line: String) {
            said += line + "\n"
            try? Data(said.utf8).write(to: .documentsDirectory.appending(path: "said"))
        }
        for (address, authority, wanted) in CommandLine.arguments.dropFirst(2).map({ $0.split(separator: "=").map(String.init) }).map({ ($0[0], mark, $0[1]) }) {
            var got: String
            do {
                let server = try Server(address: address, authority: authority)
                let (_, response) = try await NetworkTransport(authority: server.authority).send(URLRequest(url: server.url, timeoutInterval: 10), body: .none, limit: 1 << 20)
                got = "\(response.statusCode)"
            } catch ConnectionFailure.untrusted { got = "etranger" } catch { got = "\(error)" }
            if got != wanted { failures += 1 }
            say("\(got == wanted ? "ok   " : "ECHEC") \(address) -> \(got)")
        }
        say("RESULTAT \(failures)")
    }
}
S
xcrun -sdk iphonesimulator swiftc -swift-version 6 -parse-as-library -target "$(uname -m)-apple-ios18.0-simulator" \
  Packages/Lab/LabClient/Server.swift Packages/Lab/LabClient/Transport.swift "$work/Probe.swift" -o "$app/LabTLS"
echo '{}' | plutil -convert xml1 -o "$app/Info.plist" -
for pair in CFBundleIdentifier=$id CFBundleExecutable=LabTLS CFBundleName=LabTLS CFBundlePackageType=APPL CFBundleVersion=1 CFBundleShortVersionString=1 MinimumOSVersion=18.0; do
  plutil -insert "${pair%%=*}" -string "${pair#*=}" "$app/Info.plist"
done
plutil -insert LSRequiresIPhoneOS -bool YES "$app/Info.plist"
plutil -insert UILaunchScreen -json '{}' "$app/Info.plist"
plutil -insert NSAppTransportSecurity -xml "$(plutil -extract NSAppTransportSecurity xml1 -o - "$plist" | sed -n '/<dict>/,$p' | sed '/<\/plist>/d')" "$app/Info.plist"
plutil -p "$app/Info.plist" | sed -n '/NSAppTransportSecurity/,/^  }/p'
codesign -f -s - "$app" 2>/dev/null

echo "$(date +%T) app compilée"
device=$(xcrun simctl list devices booted -j | plutil -extract devices json -o - - | grep -oE '"udid" ?: ?"[0-9A-F-]+"' | head -1 | grep -oE '[0-9A-F-]{36}' || true)
if [ -z "$device" ]; then
  device=$(xcrun simctl create labo-tls "iPhone 17 Pro Max" || xcrun simctl create labo-tls "iPhone 16"); xcrun simctl bootstatus "$device" -b >/dev/null
fi
echo "$(date +%T) simulateur prêt"
xcrun simctl install "$device" "$app"
asked=(); for h in "${hosts4[@]}" "[$host6]"; do asked+=("https://$h:18444=200"); done
xcrun simctl launch --terminate-running-process "$device" "$id" "$mark" "${asked[@]}" "https://${hosts4[0]}:18445=etranger" "https://${hosts4[3]}:18445=etranger"
said=$(xcrun simctl get_app_container "$device" "$id" data)/Documents/said
for _ in $(seq 90); do ! grep -q '^RESULTAT' "$said" 2>/dev/null || break; sleep 1; done
cat "$said"
grep -q '^RESULTAT 0' "$said"
