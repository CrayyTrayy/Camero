using System.Diagnostics;
using System.Globalization;
using System.Net;
using System.Net.Sockets;

static class AndroidUsb
{
    public static string? FindAdb()
    {
        string? sdk=Environment.GetEnvironmentVariable("ANDROID_HOME") ?? Environment.GetEnvironmentVariable("ANDROID_SDK_ROOT");
        string[] folders=[Path.Combine(AppContext.BaseDirectory,"platform-tools"),
            Path.Combine(sdk??Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Android","Sdk"),"platform-tools"),
            ..(Environment.GetEnvironmentVariable("PATH")??"").Split(Path.PathSeparator,StringSplitOptions.RemoveEmptyEntries)];
        return folders.Select(folder=>Path.Combine(folder.Trim('"'),"adb.exe")).FirstOrDefault(File.Exists);
    }

    public static async Task<string?> Command(string adb,CancellationToken ct,params string[] args)
    {
        var start=new ProcessStartInfo(adb){UseShellExecute=false,CreateNoWindow=true,RedirectStandardOutput=true,RedirectStandardError=true};
        start.ArgumentList.Add("-d");
        foreach(string arg in args)start.ArgumentList.Add(arg);
        using var process=Process.Start(start)??throw new IOException("ADB");
        using var timeout=CancellationTokenSource.CreateLinkedTokenSource(ct);
        timeout.CancelAfter(TimeSpan.FromSeconds(4));
        try{
            var output=process.StandardOutput.ReadToEndAsync(timeout.Token);
            var errors=process.StandardError.ReadToEndAsync(timeout.Token);
            await process.WaitForExitAsync(timeout.Token);
            await errors;
            string result=await output;
            return process.ExitCode==0?result.Trim():null;
        }finally{
            try{if(!process.HasExited)process.Kill();}catch(InvalidOperationException){}
        }
    }
}
