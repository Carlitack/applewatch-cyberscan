// Clés jetables générées par ssh-keygen pour ces tests ; elles ne donnent accès à rien.
enum Fixtures {
    static let privateKey = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAABG5vbmUAAAAEbm9uZQAAAAAAAAABAAAAMwAAAAtzc2gtZW
    QyNTUxOQAAACDHRrNRiMC+Rb6cN4fqFVjRXrBPezq/gQC1T2A+vfYGKgAAAIiF22/6hdtv
    +gAAAAtzc2gtZWQyNTUxOQAAACDHRrNRiMC+Rb6cN4fqFVjRXrBPezq/gQC1T2A+vfYGKg
    AAAEAwwIq9xycRmFyLy3QXCqPwbcCBT0lqvgdzzUoJ88H/P8dGs1GIwL5Fvpw3h+oVWNFe
    sE97Or+BALVPYD699gYqAAAABHRlc3QB
    -----END OPENSSH PRIVATE KEY-----
    """
    static let encryptedKey = """
    -----BEGIN OPENSSH PRIVATE KEY-----
    b3BlbnNzaC1rZXktdjEAAAAACmFlczI1Ni1jdHIAAAAGYmNyeXB0AAAAGAAAABBJvXappK
    a6ek/PNMJypCnMAAAAGAAAAAEAAAAzAAAAC3NzaC1lZDI1NTE5AAAAIH3TvGmhoERQGxp1
    Ov8a09FiXeTiSWNBdueFrO+JXtOtAAAAkN1PzHoqKciJHpS9U1E8LkjQXhsVfaPRUiA+XB
    f4oIn9lIa/+R43bMg2Pf0pQRyADStBc00CFzow9Spa6OErkYg3U36bCKCyRbxU8L1rN5WU
    B3gi7RyX6ZMsOJh0HeRquJ1JU+LV5aZ9bqsbtSXZYjoslCpoJ9CYOC2zVvGOWBoEkz87dd
    DhmB7A3y75XBUDBg==
    -----END OPENSSH PRIVATE KEY-----
    """
    static let publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMdGs1GIwL5Fvpw3h+oVWNFesE97Or+BALVPYD699gYq test"
    static let fingerprint = "SHA256:sPfsFvVzRcT4fgUFpfHA8lO/vCpX9VYZz3uQ4sHl/sk"
}
