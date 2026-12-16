using System.Net;
using System.Security.Cryptography;
using System.Security.Cryptography.X509Certificates;
using Microsoft.AspNetCore.DataProtection;

namespace StreamOneTV.PlaylistManager;

public static class CertificateStore
{
    // Schannel needs a Windows key container for the TLS server certificate.
    private static X509KeyStorageFlags KeyFlags => OperatingSystem.IsWindows()
        ? X509KeyStorageFlags.UserKeySet : X509KeyStorageFlags.EphemeralKeySet;
    public static X509Certificate2 Load(string directory, IDataProtector protector, IEnumerable<IPAddress> addresses)
    {
        var path = Path.Combine(directory, "tls.bin");
        if (File.Exists(path))
        {
            var pfx = Convert.FromBase64String(protector.Unprotect(File.ReadAllText(path)));
            var saved = X509CertificateLoader.LoadPkcs12(pfx, null, KeyFlags);
            if (saved.NotAfter.ToUniversalTime() > DateTime.UtcNow.AddDays(7)) return saved;
            saved.Dispose();
        }
        using var rsa = RSA.Create(3072);
        var request = new CertificateRequest("CN=StreamOneTV Local Companion", rsa, HashAlgorithmName.SHA256, RSASignaturePadding.Pkcs1);
        request.CertificateExtensions.Add(new X509BasicConstraintsExtension(false, false, 0, true));
        request.CertificateExtensions.Add(new X509KeyUsageExtension(X509KeyUsageFlags.DigitalSignature | X509KeyUsageFlags.KeyEncipherment, true));
        request.CertificateExtensions.Add(new X509EnhancedKeyUsageExtension(new OidCollection { new Oid("1.3.6.1.5.5.7.3.1") }, false));
        var san = new SubjectAlternativeNameBuilder();
        san.AddDnsName("localhost");
        foreach (var ip in addresses.Append(IPAddress.Loopback).Distinct()) san.AddIpAddress(ip);
        request.CertificateExtensions.Add(san.Build());
        using var created = request.CreateSelfSigned(DateTimeOffset.UtcNow.AddMinutes(-5), DateTimeOffset.UtcNow.AddYears(2));
        var bytes = created.Export(X509ContentType.Pfx);
        var temp = path + ".tmp";
        File.WriteAllText(temp, protector.Protect(Convert.ToBase64String(bytes)));
        File.Move(temp, path, true);
        return X509CertificateLoader.LoadPkcs12(bytes, null, KeyFlags);
    }
    public static string Fingerprint(X509Certificate2 certificate) => Convert.ToHexString(SHA256.HashData(certificate.RawData));
}
