using System.Runtime.InteropServices;
using System.Text;

namespace Subtle.Core.Models;

/// <summary>
/// OS-native Windows DPAPI credential encryption (CryptProtectData / CryptUnprotectData, CurrentUser scope)
/// so API keys are never stored in plaintext in settings.json. Zero external NuGet dependencies.
/// </summary>
public static class CredentialVault
{
    private const string Prefix = "dpapi:";
    private const int CRYPTPROTECT_UI_FORBIDDEN = 0x1;

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct DATA_BLOB
    {
        public int cbData;
        public IntPtr pbData;
    }

    public static string Protect(string? plainText)
    {
        var clean = (plainText ?? "").Trim();
        if (string.IsNullOrEmpty(clean)) return "";

        if (!OperatingSystem.IsWindows())
        {
            return clean;
        }

        var rawBytes = Encoding.UTF8.GetBytes(clean);
        var inBlob = new DATA_BLOB();
        var outBlob = new DATA_BLOB();

        try
        {
            inBlob.cbData = rawBytes.Length;
            inBlob.pbData = Marshal.AllocHGlobal(rawBytes.Length);
            Marshal.Copy(rawBytes, 0, inBlob.pbData, rawBytes.Length);

            if (!CryptProtectData(ref inBlob, "SubtleApiKey", IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, CRYPTPROTECT_UI_FORBIDDEN, out outBlob))
            {
                return "";
            }

            var encrypted = new byte[outBlob.cbData];
            Marshal.Copy(outBlob.pbData, encrypted, 0, outBlob.cbData);
            return Prefix + Convert.ToBase64String(encrypted);
        }
        catch
        {
            return "";
        }
        finally
        {
            if (inBlob.pbData != IntPtr.Zero) Marshal.FreeHGlobal(inBlob.pbData);
            if (outBlob.pbData != IntPtr.Zero) LocalFree(outBlob.pbData);
        }
    }

    public static string Unprotect(string? stored)
    {
        var raw = (stored ?? "").Trim();
        if (string.IsNullOrEmpty(raw)) return "";

        if (!raw.StartsWith(Prefix, StringComparison.Ordinal))
        {
            return raw;
        }

        if (!OperatingSystem.IsWindows())
        {
            return "";
        }

        var cipherBytes = Array.Empty<byte>();
        try
        {
            cipherBytes = Convert.FromBase64String(raw[Prefix.Length..]);
        }
        catch
        {
            return "";
        }

        var inBlob = new DATA_BLOB();
        var outBlob = new DATA_BLOB();

        try
        {
            inBlob.cbData = cipherBytes.Length;
            inBlob.pbData = Marshal.AllocHGlobal(cipherBytes.Length);
            Marshal.Copy(cipherBytes, 0, inBlob.pbData, cipherBytes.Length);

            if (!CryptUnprotectData(ref inBlob, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, IntPtr.Zero, CRYPTPROTECT_UI_FORBIDDEN, out outBlob))
            {
                return "";
            }

            var plainBytes = new byte[outBlob.cbData];
            Marshal.Copy(outBlob.pbData, plainBytes, 0, outBlob.cbData);
            return Encoding.UTF8.GetString(plainBytes);
        }
        catch
        {
            return "";
        }
        finally
        {
            if (inBlob.pbData != IntPtr.Zero) Marshal.FreeHGlobal(inBlob.pbData);
            if (outBlob.pbData != IntPtr.Zero) LocalFree(outBlob.pbData);
        }
    }

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptProtectData(
        ref DATA_BLOB pDataIn,
        string? szDataDescr,
        IntPtr pOptionalEntropy,
        IntPtr pvReserved,
        IntPtr pPromptStruct,
        int dwFlags,
        out DATA_BLOB pDataOut);

    [DllImport("crypt32.dll", SetLastError = true, CharSet = CharSet.Unicode)]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static extern bool CryptUnprotectData(
        ref DATA_BLOB pDataIn,
        IntPtr ppszDataDescr,
        IntPtr pOptionalEntropy,
        IntPtr pvReserved,
        IntPtr pPromptStruct,
        int dwFlags,
        out DATA_BLOB pDataOut);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr LocalFree(IntPtr hMem);
}
