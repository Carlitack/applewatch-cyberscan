#!/usr/bin/env python3
"""Apple sign-in through a remote anisette server (error -29004, "possible environment mismatch").
AltStore 2.3.1 always sends the User-Agent the servers had in October 2026, whatever server it uses.
Apple wants the User-Agent and X-MMe-Client-Info of the client that generated the anisette data, so
send the ones this server reports. Also "Mac OS X" instead of "macOS", which Apple answers with
HTTP 503 (same fix as AltStore f4b8c7a, made there for AltServer only)."""
import sys

path = sys.argv[1]
source = open(path, encoding="utf-8").read()


def replace(old, new):
    global source
    assert source.count(old) == 1, "not found once: " + old[:70]
    source = source.replace(old, new)


replace("""        let response: Response = try await self.send(URLRequest(url: clientInfoURL), decoder: decoder, anisetteServerURL: serverURL)
""", """        var response: Response = try await self.send(URLRequest(url: clientInfoURL), decoder: decoder, anisetteServerURL: serverURL)
        response.clientInfo = response.clientInfo.replacingOccurrences(of: "<macOS;", with: "<Mac OS X;")
        if !response.userAgent.contains("Darwin/")
        {
            // Apple rejects most requests whose User-Agent has no Darwin version (HTTP 503).
            response.userAgent += " Darwin/16.7.0"
        }
        ALTAppleAPI.shared.authenticationUserAgent = response.userAgent
""")

open(path, "w", encoding="utf-8").write(source)
print("Connexion Apple : identité du serveur anisette utilisée")
