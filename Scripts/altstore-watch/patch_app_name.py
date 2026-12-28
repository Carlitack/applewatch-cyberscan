#!/usr/bin/env python3
"""Apple sign-in since 25 December 2026 (errors -20970, then -29004).

-20970: Apple answers "Your account information was entered incorrectly", without looking at the account,
when the password exchange does not say which app it comes from. Any name is accepted, so AltStore gives
its own. Same cause as rileytestut/AltSign #68 and #69 (not merged on 28 December 2026).

-29004: Apple then refuses most new anisette identities, for good, unless they are set up with a serial number:
on 26 December the author of Sidelight counted 43 of 43 accepted with C02000000000 (which iloader sends too and
is no real Mac's), 0 of 26 without. If one is refused all the same, sign in again with another, at most MAX times,
as SideInstaller 2.7.1 does. The identity Apple accepts is kept, so this happens once."""
import sys

MAX = 20
altsign_path, operation_path, anisette_path = sys.argv[1:4]


def patch(path, replacements):
    source = open(path, encoding="utf-8").read()
    for old, new in replacements:
        assert source.count(old) == 1, f"{path}: found {source.count(old)} times: {old[:90]!r}"
        source = source.replace(old, new)
    open(path, "w", encoding="utf-8").write(source)


patch(altsign_path, [
    ("""            let httpHeaders = [
                "Content-Type": "text/x-xml-plist",
                "X-MMe-Client-Info": anisetteData.deviceDescription,
""", """            var httpHeaders = [
                "Content-Type": "text/x-xml-plist",
                "X-MMe-Client-Info": anisetteData.deviceDescription,
"""),
    ("""                "User-Agent": self.userAgent
            ]
            
            let bodyData = try PropertyListSerialization.data(fromPropertyList: parameters, format: .xml, options: 0)
""", """                "User-Agent": self.userAgent
            ]
            
            // Apple answers -20970 when the password exchange does not name the app it comes from.
            if let step = requestParameters["o"] as? String, step == "init" || step == "complete"
            {
                httpHeaders["X-Apple-I-Client-Bundle-Id"] = "com.rileytestut.AltStore"
                httpHeaders["X-Apple-Client-App-Name"] = "AltStore"
            }
            
            let bodyData = try PropertyListSerialization.data(fromPropertyList: parameters, format: .xml, options: 0)
"""),
])

patch(operation_path, [
    ("""    private var appleIDPassword: String?
    private var shouldShowInstructions = false
""", """    private var appleIDPassword: String?
    private var shouldShowInstructions = false
    private var refusedAnisetteIdentities = 0
"""),
    ("""                    if let account = account, let session = session
                    {
                        completionHandler(.success((account, session)))
                    }
                    else
                    {
                        completionHandler(.failure(error ?? OperationError.unknown()))
                    }
""", f"""                    if let account = account, let session = session
                    {{
                        completionHandler(.success((account, session)))
                    }}
                    else if let refusal = error as NSError?, refusal.domain == ALTUnderlyingAppleAPIErrorDomain, refusal.code == -29004,
                            UserDefaults.shared.prefersRemoteAltServer, self.refusedAnisetteIdentities < {MAX - 1}, !self.isCancelled
                    {{
                        // Apple never accepts an anisette identity it has refused: sign in with a new one.
                        self.refusedAnisetteIdentities += 1
                        Logger.sideload.notice("Apple refused anisette identity \\(self.refusedAnisetteIdentities) (-29004). Trying another one.")
                        
                        Keychain.shared.anisetteIdentityKey = nil
                        Keychain.shared.anisetteADIPB = nil
                        self.authenticate(appleID: appleID, password: password, completionHandler: completionHandler)
                    }}
                    else
                    {{
                        completionHandler(.failure(error ?? OperationError.unknown()))
                    }}
"""),
])
patch(anisette_path, [
    ("""        request.setValue(identity.deviceID, forHTTPHeaderField: "X-Mme-Device-Id")
""", """        request.setValue(identity.deviceID, forHTTPHeaderField: "X-Mme-Device-Id")
        request.setValue("C02000000000", forHTTPHeaderField: "X-Apple-I-SRL-NO") // Without one, Apple refuses most new identities (-29004).
"""),
])
print("Connexion Apple : AltStore donne son nom, nouvelle identité si Apple refuse la première")
