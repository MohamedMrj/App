// PC Control Center launcher: a Windows (GUI-subsystem) program, so no console
// window is ever created. It starts Windows PowerShell 5.1 with CreateNoWindow,
// waits, and reports a failed start instead of failing silently.
// Built locally by Launcher\Build-Launcher.ps1 (.NET Framework compiler, in-box).
using System;
using System.Diagnostics;
using System.IO;
using System.Windows.Forms;

static class PccLauncher
{
    [STAThread]
    static int Main()
    {
        string dir = AppDomain.CurrentDomain.BaseDirectory;
        string script = Path.Combine(dir, "Dashboard.ps1");
        string ps = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), @"WindowsPowerShell\v1.0\powershell.exe");
        if (!File.Exists(script))
        {
            MessageBox.Show("Dashboard.ps1 was not found next to the launcher:\n" + dir, "PC Control Center", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 2;
        }
        var psi = new ProcessStartInfo(ps, "-NoLogo -NoProfile -STA -NonInteractive -ExecutionPolicy Bypass -File \"" + script + "\"");
        psi.UseShellExecute = false;
        psi.CreateNoWindow = true;
        psi.WorkingDirectory = dir;
        psi.RedirectStandardError = true;
        psi.RedirectStandardOutput = true;
        Process p;
        try { p = Process.Start(psi); }
        catch (Exception ex)
        {
            MessageBox.Show("Could not start Windows PowerShell:\n" + ex.Message, "PC Control Center", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 3;
        }
        using (p)
        {
            var err = p.StandardError.ReadToEndAsync();
            var outp = p.StandardOutput.ReadToEndAsync();
            p.WaitForExit();
            if (p.ExitCode != 0)
            {
                string log = "";
                try
                {
                    string logDir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), @"SystemManagement\Logs\Dashboard");
                    Directory.CreateDirectory(logDir);
                    log = Path.Combine(logDir, "Launcher-last-error.txt");
                    File.WriteAllText(log, DateTime.Now.ToString("o") + "\r\nExit code: " + p.ExitCode + "\r\n\r\n--- stderr ---\r\n" + err.Result + "\r\n--- stdout ---\r\n" + outp.Result);
                }
                catch { }
                string text = err.Result;
                int cut = text.IndexOf("#< CLIXML", StringComparison.Ordinal);
                if (cut >= 0) text = text.Substring(0, cut);
                if (text.Length > 1200) text = text.Substring(0, 1200) + "...";
                MessageBox.Show("PC Control Center stopped unexpectedly (exit code " + p.ExitCode + ").\n\n" + text.Trim() + (log.Length > 0 ? "\n\nFull details: " + log : ""),
                    "PC Control Center", MessageBoxButtons.OK, MessageBoxIcon.Error);
            }
            return p.ExitCode;
        }
    }
}
