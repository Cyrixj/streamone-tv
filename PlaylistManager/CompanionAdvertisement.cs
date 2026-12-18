using System.Runtime.InteropServices;

namespace StreamOneTV.PlaylistManager;

internal static class CompanionAdvertisement
{
    private const int RequestPending = 9506;
    private static readonly RegisterCallback Completion = (status, requested, instance) =>
    {
        if (instance != 0) DnsServiceFreeInstance(instance);
        if (requested != instance) DnsServiceFreeInstance(requested);
        if (status != 0) Console.Error.WriteLine($"StreamNit discovery registration failed ({status}). Use the manual connection option.");
    };

    public static void Start(int port, string fingerprint)
    {
        if (!OperatingSystem.IsWindows()) return;
        var label = new string(Environment.MachineName.Where(c => char.IsAsciiLetterOrDigit(c) || c == '-').Take(32).ToArray()).Trim('-');
        if (label.Length == 0) label = "Windows-PC";
        var key = Marshal.StringToCoTaskMemUni("version");
        var value = Marshal.StringToCoTaskMemUni("1");
        nint instance;
        try
        {
            // Pass pointers to arrays containing one UTF-16 string pointer each.
            instance = DnsServiceConstructInstance($"{label}-{fingerprint[..16]}._streamnit._tcp.local",
                $"{label}.local", 0, 0, (ushort)port, 0, 0, 1, ref key, ref value);
        }
        finally
        {
            Marshal.FreeCoTaskMem(key);
            Marshal.FreeCoTaskMem(value);
        }
        if (instance == 0)
        {
            Console.Error.WriteLine("StreamNit could not prepare local discovery. Use the manual connection option.");
            return;
        }
        var request = new RegisterRequest { Version = 1, Instance = instance, Context = instance,
            Completion = Marshal.GetFunctionPointerForDelegate(Completion) };
        var status = DnsServiceRegister(ref request, 0);
        if (status != RequestPending)
        {
            DnsServiceFreeInstance(instance);
            Console.Error.WriteLine($"StreamNit discovery could not start ({status}). Use the manual connection option.");
        }
    }

    [UnmanagedFunctionPointer(CallingConvention.Winapi)]
    private delegate void RegisterCallback(int status, nint context, nint instance);

    [StructLayout(LayoutKind.Sequential)]
    private struct RegisterRequest
    {
        public uint Version, InterfaceIndex;
        public nint Instance, Completion, Context, Credentials;
        public int UnicastEnabled;
    }

    [DllImport("dnsapi.dll", ExactSpelling = true, CharSet = CharSet.Unicode)]
    private static extern nint DnsServiceConstructInstance(string name, string host, nint ipv4, nint ipv6,
        ushort port, ushort priority, ushort weight, uint propertyCount, ref nint keys, ref nint values);

    [DllImport("dnsapi.dll", ExactSpelling = true)]
    private static extern int DnsServiceRegister(ref RegisterRequest request, nint cancel);

    [DllImport("dnsapi.dll", ExactSpelling = true)]
    private static extern void DnsServiceFreeInstance(nint instance);
}
