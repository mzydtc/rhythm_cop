// Compiled as a standalone Windows GUI executable by tools/package-windows.ps1.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Windows.Forms;

internal static class Updater
{
    const string Manifest = "beatpeck.files";
    const string App = "BeatPeck.exe";
    static readonly string Job = AppDomain.CurrentDomain.BaseDirectory.TrimEnd('\\');
    static readonly string Root = Path.GetDirectoryName(Job);
    static readonly string Stage = Path.Combine(Job, "new");
    static readonly string Backup = Path.Combine(Job, "previous");
    static readonly string Package = Path.Combine(Root, ".beatpeck-update.zip");
    static readonly StringComparer Names = StringComparer.OrdinalIgnoreCase;

    static void Log(string message)
    {
        try
        {
            var path = Path.Combine(Root, ".beatpeck-update.log");
            if (File.Exists(path) && (File.GetAttributes(path) & FileAttributes.ReparsePoint) != 0) return;
            File.AppendAllText(path, DateTime.Now.ToString("s") + " " + message + Environment.NewLine);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    static void Require(bool ok)
    {
        if (!ok) throw new InvalidDataException();
    }

    static string PlatformOf(string executable)
    {
        using (var reader = new BinaryReader(File.OpenRead(executable)))
        {
            reader.BaseStream.Position = 0x3c;
            reader.BaseStream.Position = reader.ReadInt32();
            Require(reader.ReadUInt32() == 0x4550);
            switch (reader.ReadUInt16())
            {
                case 0x8664: return "windows-x64";
                case 0xaa64: return "windows-arm64";
                default: throw new InvalidDataException();
            }
        }
    }

    static Version VersionOf(string executable)
    {
        var info = FileVersionInfo.GetVersionInfo(executable);
        return new Version(info.FileMajorPart, info.FileMinorPart, info.FileBuildPart);
    }

    // The final 512 ASCII bytes are a base64 RSA-3072 signature. Everything
    // before them, including the ZIP comment length and release identity, is signed.
    static void Verify(FileStream input, string platform, string version, string expected)
    {
        var prefix = Encoding.ASCII.GetBytes("BeatPeck/1 " + platform + " " + version + " ");
        long signedLength = input.Length - 512;
        if (signedLength < prefix.Length + 22) throw new CryptographicException();
        using (var hash = SHA256.Create())
        {
            var digest = BitConverter.ToString(hash.ComputeHash(input)).Replace("-", "");
            if (!Names.Equals(digest, expected)) throw new CryptographicException();
            input.Position = signedLength - prefix.Length - 2;
            var reader = new BinaryReader(input, Encoding.ASCII, true);
            if (reader.ReadUInt16() != prefix.Length + 512 ||
                !reader.ReadBytes(prefix.Length).SequenceEqual(prefix))
                throw new CryptographicException();
            var signature = Convert.FromBase64String(Encoding.ASCII.GetString(reader.ReadBytes(512)));
            input.Position = 0;
            var buffer = new byte[65536];
            while (input.Position < signedLength)
            {
                int count = input.Read(buffer, 0, (int)Math.Min(buffer.Length, signedLength - input.Position));
                if (count == 0) throw new EndOfStreamException();
                hash.TransformBlock(buffer, 0, count, buffer, 0);
            }
            hash.TransformFinalBlock(buffer, 0, 0);
            using (var key = new RSACryptoServiceProvider())
            using (var resource = typeof(Updater).Assembly.GetManifestResourceStream("publisher.xml"))
            using (var text = new StreamReader(resource))
            {
                key.PersistKeyInCsp = false;
                key.FromXmlString(text.ReadToEnd());
                if (!key.VerifyHash(hash.Hash, "SHA256", signature)) throw new CryptographicException();
            }
            input.Position = 0;
        }
    }

    static string SafePath(string root, string name)
    {
        Require(name.StartsWith("data/", StringComparison.Ordinal) ||
            (!name.Contains("/") && (Names.Equals(name, App) || Names.Equals(name, Manifest) ||
             Names.Equals(name, "Updater.exe") || Names.Equals(name, "native_assets.json") ||
             name.EndsWith(".dll", StringComparison.OrdinalIgnoreCase))));
        var path = root;
        foreach (string part in name.Split('/'))
        {
            Require(part.Length > 0 && !part.EndsWith(".") && !part.EndsWith(" ") &&
                part.IndexOfAny(Path.GetInvalidFileNameChars()) < 0);
            path = Path.Combine(path, part);
            if (Directory.Exists(path) || File.Exists(path))
                Require((File.GetAttributes(path) & FileAttributes.ReparsePoint) == 0);
        }
        return path;
    }

    static HashSet<string> ReadManifest(string root)
    {
        var files = new HashSet<string>(File.ReadAllLines(SafePath(root, Manifest)), Names);
        foreach (string name in files) SafePath(root, name);
        foreach (string name in new[] { App, "Updater.exe", Manifest, "flutter_windows.dll",
                                         "audio_core.dll", "data/app.so", "data/icudtl.dat" })
            Require(files.Contains(name));
        return files;
    }

    static HashSet<string> Prepare(string version, string digest)
    {
        var current = Path.Combine(Root, App);
        var platform = PlatformOf(current);
        Require(new Version(version) > VersionOf(current));
        var files = new HashSet<string>(Names);
        using (var input = File.OpenRead(Package))
        {
            Verify(input, platform, version, digest);
            Directory.CreateDirectory(Stage);
            using (var zip = new ZipArchive(input, ZipArchiveMode.Read))
            {
                long remaining = 2L * 1024 * 1024 * 1024;
                var buffer = new byte[65536];
                foreach (var entry in zip.Entries)
                {
                    Require(entry.FullName.StartsWith("BeatPeck/", StringComparison.Ordinal));
                    string name = entry.FullName.Substring("BeatPeck/".Length);
                    Require(files.Add(name) && files.Count <= 50000 && entry.Length <= remaining);
                    var target = SafePath(Stage, name);
                    Directory.CreateDirectory(Path.GetDirectoryName(target));
                    using (var source = entry.Open())
                    using (var output = File.Open(target, FileMode.CreateNew))
                    {
                        int count;
                        while ((count = source.Read(buffer, 0, buffer.Length)) > 0)
                        {
                            remaining -= count;
                            Require(remaining >= 0);
                            output.Write(buffer, 0, count);
                        }
                        Require(output.Length == entry.Length);
                    }
                }
            }
        }
        Require(files.SetEquals(ReadManifest(Stage)));
        var executable = Path.Combine(Stage, App);
        Require(PlatformOf(executable) == platform && VersionOf(executable).ToString() == version);
        return files;
    }

    static void Move(string from, string to, string name)
    {
        string target = SafePath(to, name);
        Directory.CreateDirectory(Path.GetDirectoryName(target));
        File.Move(SafePath(from, name), target);
    }

    static Process Launch(bool rollback)
    {
        var start = new ProcessStartInfo(Path.Combine(Root, App)) {
            WorkingDirectory = Root, UseShellExecute = false
        };
        start.EnvironmentVariables["BEATPECK_UPDATE_JOB"] = Path.GetFileName(Job);
        start.EnvironmentVariables["BEATPECK_ROLLBACK"] = rollback ? "1" : "0";
        return Process.Start(start);
    }

    static bool Started(Process child)
    {
        var clock = Stopwatch.StartNew();
        string marker = Path.Combine(Job, "started");
        while (!child.WaitForExit(200) && clock.Elapsed.TotalSeconds < 60)
        {
            try
            {
                if (File.Exists(marker) && File.ReadAllText(marker) == child.Id.ToString())
                {
                    child.Refresh();
                    if (child.MainWindowHandle != IntPtr.Zero)
                        return !child.WaitForExit(1500);
                }
            }
            catch (IOException) { /* The new process is still writing the marker. */ }
        }
        return false;
    }

    static void Apply(HashSet<string> oldFiles, HashSet<string> newFiles)
    {
        var saved = new List<string>();
        var installed = new List<string>();
        try
        {
            foreach (var name in oldFiles)
            {
                if (!File.Exists(SafePath(Root, name))) continue;
                Move(Root, Backup, name);
                saved.Add(name);
            }
            foreach (var name in newFiles)
            {
                Move(Stage, Root, name);
                installed.Add(name);
            }
            using (var child = Launch(false))
            {
                bool healthy = false;
                try
                {
                    healthy = Started(child);
                    if (healthy)
                    {
                        Log("Updated and restarted: " + VersionOf(Path.Combine(Root, App)));
                        return;
                    }
                    throw new InvalidDataException("New window did not start.");
                }
                finally
                {
                    if (!healthy && !child.HasExited)
                    {
                        child.Kill();
                        child.WaitForExit(10000);
                    }
                }
            }
        }
        catch (Exception error)
        {
            Log("Rolling back: " + error.Message);
            foreach (var name in installed) Move(Root, Stage, name);
            foreach (var name in saved) Move(Backup, Root, name);
            File.Delete(Path.Combine(Job, "started"));
            Log("Restored " + VersionOf(Path.Combine(Root, App)));
            try
            {
                using (var child = Launch(true))
                {
                    if (Started(child)) return;
                }
            }
            catch (Exception launchError) { Log("Restart failed: " + launchError.Message); }
            MessageBox.Show("更新失败，已恢复旧版本。请手动打开：\n" + Path.Combine(Root, App),
                "BeatPeck", MessageBoxButtons.OK, MessageBoxIcon.Warning);
        }
    }

    static bool WaitForExit(Process parent)
    {
        File.WriteAllText(Path.Combine(Job, "ready"), "");
        var clock = Stopwatch.StartNew();
        while (!parent.WaitForExit(200))
        {
            if (File.Exists(Path.Combine(Job, "cancel")) || clock.Elapsed.TotalMinutes > 3)
                return false;
        }
        return File.Exists(Path.Combine(Job, "apply")) && !File.Exists(Path.Combine(Job, "cancel"));
    }

    static void Main(string[] args)
    {
        if (args.Length != 3 || !Path.GetFileName(Job).StartsWith(".beatpeck-update-") ||
            Directory.Exists(Stage) || Directory.Exists(Backup)) return;
        var failure = "busy";
        bool replacing = false;
        try
        {
            using (var updateLock = new FileStream(Path.Combine(Root, ".beatpeck-update.lock"),
                FileMode.OpenOrCreate, FileAccess.Write, FileShare.None, 1, FileOptions.DeleteOnClose))
            using (var parent = Process.GetProcessById(int.Parse(args[0])))
            {
                failure = "package";
                Require(Names.Equals(parent.MainModule.FileName, Path.Combine(Root, App)));
                Log("Preparing " + args[1]);
                var oldFiles = ReadManifest(Root);
                var newFiles = Prepare(args[1], args[2]);
                foreach (var name in newFiles)
                    Require(oldFiles.Contains(name) || !File.Exists(SafePath(Root, name)));
                if (WaitForExit(parent))
                {
                    Log("Installing " + args[1]);
                    replacing = true;
                    Apply(oldFiles, newFiles);
                    replacing = false;
                    try { File.Delete(Package); } catch (IOException) { }
                }
                else Log("Cancelled or timed out before installation.");
            }
        }
        catch (Exception error)
        {
            Log("Failed: " + error.Message);
            if (replacing)
            {
                MessageBox.Show("更新恢复失败，请保留备份并手动恢复：\n" + Backup + "\n" + error.Message,
                    "BeatPeck", MessageBoxButtons.OK, MessageBoxIcon.Error);
                return;
            }
            if (error is CryptographicException || error is FormatException) failure = "signature";
            if (error is IOException && failure != "busy") failure = "io";
            File.WriteAllText(Path.Combine(Job, "error"), failure, new UTF8Encoding(false));
        }
        finally
        {
            if (!replacing)
            {
                try
                {
                    foreach (var directory in new[] { Stage, Backup })
                    {
                        try { if (Directory.Exists(directory)) Directory.Delete(directory, true); }
                        catch (IOException error) { Log("Cleanup: " + error.Message); }
                        catch (UnauthorizedAccessException error) { Log("Cleanup: " + error.Message); }
                    }
                    foreach (string marker in new[] { "apply", "started", "ready", "cancel" })
                        File.Delete(Path.Combine(Job, marker));
                    File.WriteAllText(Path.Combine(Job, "finished"), "");
                }
                catch (IOException) { }
            }
        }
    }
}
