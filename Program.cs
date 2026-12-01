using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Reflection;
using System.Security.Principal;

// Self-contained launcher for AdobeNuke.ps1.
// - Re-launches itself elevated (UAC prompt) when not already admin.
// - Extracts the embedded PowerShell engine to a temp file and runs it with
//  ExecutionPolicy Bypass. All command-line switches are forwarded to the script.
internal static class Program
{
    [STAThread]
    private static int Main(string[] args)
    {
        try
        {
            if (!IsAdministrator())
            {
                try
                {
                    string exe = Assembly.GetExecutingAssembly().Location;
                    var psi = new ProcessStartInfo
                    {
                        FileName = exe,
                        Arguments = BuildArgumentList(args),
                        Verb = "runas",          // triggers the UAC elevation prompt
                        UseShellExecute = true
                    };
                    Process.Start(psi);
                    return 0;
                }
                catch (Exception ex)
                {
                    Console.WriteLine("Elevation was cancelled or failed: " + ex.Message);
                    Console.WriteLine("Please right-click AdobeNuke.exe and choose 'Run as administrator'.");
                    return 1;
                }
            }

            // Extract embedded PowerShell script.
            string scriptPath = Path.Combine(
                Path.GetTempPath(),
                "AdobeNuke_" + Guid.NewGuid().ToString("N") + ".ps1");

            using (Stream stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("AdobeNuke.ps1"))
            {
                if (stream == null)
                {
                    Console.WriteLine("ERROR: Embedded script resource 'AdobeNuke.ps1' is missing.");
                    return 1;
                }

                using (var file = new FileStream(scriptPath, FileMode.Create, FileAccess.Write))
                {
                    stream.CopyTo(file);
                }
            }

            string logDir = AppDomain.CurrentDomain.BaseDirectory;

            string psArgs = "-NoProfile -ExecutionPolicy Bypass -File \"" + scriptPath + "\""
                          + " -LogDir \"" + EscapeArg(logDir) + "\"";

            foreach (string a in args)
            {
                psArgs += " \"" + EscapeArg(a) + "\"";
            }

            var start = new ProcessStartInfo
            {
                FileName = "powershell.exe",
                Arguments = psArgs,
                UseShellExecute = false
            };

            using (Process proc = Process.Start(start))
            {
                proc.WaitForExit();
                int exitCode = proc.ExitCode;
                try { File.Delete(scriptPath); } catch { }
                return exitCode;
            }
        }
        catch (Exception ex)
        {
            Console.WriteLine("Fatal error: " + ex);
            return 1;
        }
    }

    private static bool IsAdministrator()
    {
        using (WindowsIdentity identity = WindowsIdentity.GetCurrent())
        {
            return new WindowsPrincipal(identity).IsInRole(WindowsBuiltInRole.Administrator);
        }
    }

    private static string EscapeArg(string s)
    {
        return s.Replace("\"", "\\\"");
    }

    private static string BuildArgumentList(IEnumerable<string> args)
    {
        var parts = new List<string>();
        foreach (string a in args)
        {
            parts.Add("\"" + EscapeArg(a) + "\"");
        }
        return string.Join(" ", parts);
    }
}
