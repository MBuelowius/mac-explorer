using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using Files.Shared.Helpers;

namespace Files.Core;

public static class Port
{
    public const string UpstreamCommit = "37506839c60b405b5d6c4966052666842121bca9";

    [UnmanagedCallersOnly(EntryPoint = "files_port_execute", CallConvs = [typeof(CallConvCdecl)])]
    public static nint ExecuteNative(nint request)
    {
        try
        {
            return Marshal.StringToCoTaskMemUTF8(Execute(Marshal.PtrToStringUTF8(request) ?? "null"));
        }
        catch (Exception)
        {
            // Allocation failure cannot be reported using another allocation.
            return 0;
        }
    }

    [UnmanagedCallersOnly(EntryPoint = "files_port_free", CallConvs = [typeof(CallConvCdecl)])]
    public static void FreeNative(nint response)
    {
        try { Marshal.FreeCoTaskMem(response); }
        catch (Exception) { /* The ABI cannot propagate managed exceptions. */ }
    }

    public static string Execute(string request)
    {
        try
        {
            using var document = JsonDocument.Parse(request);
            var root = document.RootElement;
            string operation = root.TryGetProperty("op", out var op) ? op.GetString()! : Required(root, "operation");
            using var output = new MemoryStream();
            using (var writer = new Utf8JsonWriter(output))
            {
                writer.WriteStartObject();
                writer.WriteBoolean("ok", true);
                switch (operation)
                {
                    case "health":
                        writer.WriteNumber("version", 1);
                        writer.WriteString("upstreamCommit", UpstreamCommit);
                        break;
                    case "enumerate":
                        var directory = Path.GetFullPath(Required(root, "path"));
                        bool showHidden = root.TryGetProperty("showHidden", out var hidden) && hidden.GetBoolean();
                        WriteStrings(writer, "paths", Directory.EnumerateFileSystemEntries(directory)
                            .Where(path => showHidden || !Path.GetFileName(path).StartsWith('.'))
                            .Order(StringComparer.Ordinal));
                        break;
                    case "checksum":
                        using (var stream = File.OpenRead(Required(root, "path")))
                        {
                            var algorithm = Required(root, "algorithm").Replace("-", "", StringComparison.Ordinal).ToUpperInvariant();
                            var task = algorithm switch
                            {
                                "CRC32" => ChecksumHelpers.CreateCRC32(stream, default),
                                "SHA256" => ChecksumHelpers.CreateSHA256(stream, default),
                                "SHA1" => ChecksumHelpers.CreateSHA1(stream, default),
                                "MD5" => ChecksumHelpers.CreateMD5(stream, default),
                                "SHA384" => ChecksumHelpers.CreateSHA384(stream, default),
                                "SHA512" => ChecksumHelpers.CreateSHA512(stream, default),
                                _ => throw new ArgumentException("Unsupported checksum algorithm.")
                            };
                            writer.WriteString("digest", task.GetAwaiter().GetResult().ToLowerInvariant());
                        }
                        break;
                    case "renamePlan":
                        var find = Optional(root, "find");
                        var replacement = Optional(root, "replacement");
                        var prefix = Optional(root, "prefix");
                        var suffix = Optional(root, "suffix");
                        WriteStrings(writer, "names", Paths(root).Select(path => Rename(path, find, replacement, prefix, suffix)));
                        break;
                    case "adaptiveLayout":
                        var paths = Paths(root);
                        var media = paths.Count(path => !Directory.Exists(path) &&
                            (FileExtensionHelpers.IsAudioFile(path) || FileExtensionHelpers.IsVideoFile(path) || FileExtensionHelpers.IsImageFile(path)));
                        writer.WriteString("layout", paths.Length > 0 && 100f * media / paths.Length > 60f ? "icons" : "details");
                        break;
                    default: throw new ArgumentException("Unknown operation.");
                }
                writer.WriteEndObject();
            }
            return Encoding.UTF8.GetString(output.ToArray());
        }
        catch (Exception error)
        {
            using var output = new MemoryStream();
            using (var writer = new Utf8JsonWriter(output))
            {
                writer.WriteStartObject();
                writer.WriteBoolean("ok", false);
                writer.WriteString("error", error.Message);
                writer.WriteEndObject();
            }
            return Encoding.UTF8.GetString(output.ToArray());
        }
    }

    private static string Required(JsonElement root, string key) => root.GetProperty(key).GetString() is { Length: > 0 } value && !value.Contains('\0')
        ? value : throw new ArgumentException($"Invalid {key}.");
    private static string Optional(JsonElement root, string key) => root.TryGetProperty(key, out var value) ? value.GetString() ?? throw new ArgumentException($"Invalid {key}.") : "";
    private static string[] Paths(JsonElement root) => root.GetProperty("paths").EnumerateArray().Select(value =>
        value.GetString() is { Length: > 0 } path && !path.Contains('\0') ? path : throw new ArgumentException("Invalid path.")).ToArray();

    private static string Rename(string path, string find, string replacement, string prefix, string suffix)
    {
        var name = Path.GetFileName(Path.TrimEndingDirectorySeparator(path));
        var extension = Directory.Exists(path) || name.LastIndexOf('.') <= 0 ? "" : Path.GetExtension(name);
        var stem = name[..(name.Length - extension.Length)];
        if (find.Length > 0) stem = stem.Replace(find, replacement, StringComparison.Ordinal);
        var result = prefix + stem + suffix + extension;
        if (string.IsNullOrEmpty(result) || result is "." or ".." || result.IndexOfAny(['/', '\0']) >= 0)
            throw new ArgumentException("Invalid planned name.");
        return result;
    }

    private static void WriteStrings(Utf8JsonWriter writer, string key, IEnumerable<string> values)
    {
        writer.WriteStartArray(key);
        foreach (var value in values) writer.WriteStringValue(value);
        writer.WriteEndArray();
    }
}
