#if canImport(Security)
import Foundation
import Security
import Testing
@testable import LabClient

// Certificates made for this test, valid in June 2026. Their keys were thrown
// away. Both authorities have the same name.
private let authority = "MIIBZTCCAQygAwIBAgIBZDAKBggqhkjOPQQDAjAZMRcwFQYDVQQDEw5UZXN0IGF1dGhvcml0eTAeFw0yNjAxMDEwMDAwMDBaFw0zNjAxMDEwMDAwMDBaMBkxFzAVBgNVBAMTDlRlc3QgYXV0aG9yaXR5MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAExjJkZa38Q/NvwxB01dV9QcTY7/oikyJM8T7j+px8Cnavr5n2Iq25++4gX+DjlsHhxeQYIHbgpN5h9lG2ORo4TqNFMEMwDgYDVR0PAQH/BAQDAgIEMBIGA1UdEwEB/wQIMAYBAf8CAQAwHQYDVR0OBBYEFCD/3Rx4NN3f1iG+LUqWC88+hss4MAoGCCqGSM49BAMCA0cAMEQCICqhC+Wc1gxpAOCrn8DAOczDdkVKzUVB3OofO7by79CiAiA0e6tZ7G2jP01Fr5hr+AAC/ZlgzFiRtXGUlutyjk0pkw=="
private let server = "MIIBkTCCATegAwIBAgICAMgwCgYIKoZIzj0EAwIwGTEXMBUGA1UEAxMOVGVzdCBhdXRob3JpdHkwHhcNMjYwNjAxMDAwMDAwWhcNMjYwNzAxMDAwMDAwWjAWMRQwEgYDVQQDEwtUZXN0IHNlcnZlcjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABPoK/5ZEQ1DRiWtQ4WI2+bWoXzNcUGg4I4+DdxoSQCVcOq29GA1K7MZwhdTUD7HgKVApI2PKfMQ5diN5sO/Zoj6jcjBwMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUEDDAKBggrBgEFBQcDATAMBgNVHRMBAf8EAjAAMB8GA1UdIwQYMBaAFCD/3Rx4NN3f1iG+LUqWC88+hss4MBoGA1UdEQQTMBGCCW5hcy5sb2NhbIcEwAACATAKBggqhkjOPQQDAgNIADBFAiAzSPLXFW7NdBvEn6YJtQ6Wn/FbvSQHDfz7xjr6mTFqbwIhAMpw3w4LiJOV1/gq+uRdjWU7/NUsNyJceux8N1FkXdvi"
private let otherAuthority = "MIIBZzCCAQygAwIBAgIBZTAKBggqhkjOPQQDAjAZMRcwFQYDVQQDEw5UZXN0IGF1dGhvcml0eTAeFw0yNjAxMDEwMDAwMDBaFw0zNjAxMDEwMDAwMDBaMBkxFzAVBgNVBAMTDlRlc3QgYXV0aG9yaXR5MFkwEwYHKoZIzj0CAQYIKoZIzj0DAQcDQgAEcDJYRsPGKfuUfNXHs3AqmIpLE59aK+zpB5hzuo3NDALVr+t6wwdoLwGH7Ajd/hUkANBqwXiseHp6BxapitTQ66NFMEMwDgYDVR0PAQH/BAQDAgIEMBIGA1UdEwEB/wQIMAYBAf8CAQAwHQYDVR0OBBYEFAT+KOh/775qWq6KdfuKNDvlb/t0MAoGCCqGSM49BAMCA0kAMEYCIQCQpY0C//xPLXkoY11EX27B3ZruW3If8NkWK6orolqX/AIhAM/OoZ2Y7Vc/zufz77TaOMuLIM6LQiM/4RYHMvtWzYvr"
private let otherServer = "MIIBkTCCATegAwIBAgICAMkwCgYIKoZIzj0EAwIwGTEXMBUGA1UEAxMOVGVzdCBhdXRob3JpdHkwHhcNMjYwNjAxMDAwMDAwWhcNMjYwNzAxMDAwMDAwWjAWMRQwEgYDVQQDEwtUZXN0IHNlcnZlcjBZMBMGByqGSM49AgEGCCqGSM49AwEHA0IABDAmkBtmbskF8EPpJa7/xZXB+IL9EZfWThZqMl5FAGauRvjkcHelySzc97kbu9RonE+Fl4cEYXqMoCZUiIM8nZejcjBwMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUEDDAKBggrBgEFBQcDATAMBgNVHRMBAf8EAjAAMB8GA1UdIwQYMBaAFAT+KOh/775qWq6KdfuKNDvlb/t0MBoGA1UdEQQTMBGCCW5hcy5sb2NhbIcEwAACATAKBggqhkjOPQQDAgNIADBFAiBWj/5uNWFv4LU1JxvqWhoLG8QBj3e7z+POTtXcaLXRfAIhALciAkTeHVkCYzTdUut/zzZsBvhAhS6A6tirQKEJdlEc"
private let mark = "44346f0326c352bb64fb0713b5e3a3204881669fc83f682e04d79e12237a0e0a"
private let june = Date(timeIntervalSince1970: 1_781_000_000)

/// Only a Mac or a phone can run these: Linux has another TLS.
@Suite struct TrustTests {
    private func trust(_ chain: [String], host: String = "192.0.2.1", at date: Date = june) throws -> SecTrust {
        let certificates = try chain.map {
            let bytes = try #require(Data(base64Encoded: $0))
            return try #require(SecCertificateCreateWithData(nil, bytes as CFData))
        }
        var trust: SecTrust?
        #expect(SecTrustCreateWithCertificates(certificates as CFArray, SecPolicyCreateSSL(true, host as CFString), &trust) == errSecSuccess)
        let made = try #require(trust)
        #expect(SecTrustSetVerifyDate(made, date as CFDate) == errSecSuccess)
        return made
    }

    @Test(arguments: ["192.0.2.1", "nas.local"]) func theRegisteredAuthorityIsTrusted(host: String) throws {
        #expect(NetworkTransport.isSigned(try trust([server, authority], host: host), by: mark))
    }

    @Test func nobodyElseIs() throws {
        // Another authority, with the same name.
        #expect(!NetworkTransport.isSigned(try trust([otherServer, otherAuthority]), by: mark))
        // A stranger who shows the certificate of the right one, which is public.
        #expect(!NetworkTransport.isSigned(try trust([otherServer, authority]), by: mark))
        #expect(!NetworkTransport.isSigned(try trust([otherServer, otherAuthority, authority]), by: mark))
        // The right server that does not show its authority.
        #expect(!NetworkTransport.isSigned(try trust([server]), by: mark))
    }

    @Test func namesAndDatesStillCount() throws {
        #expect(!NetworkTransport.isSigned(try trust([server, authority], host: "192.0.2.2"), by: mark))
        #expect(!NetworkTransport.isSigned(try trust([server, authority], at: june + 60 * 86400), by: mark))
    }
}
#endif
