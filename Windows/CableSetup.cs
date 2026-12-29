using System.Diagnostics;
using System.Security.Cryptography;
using System.IO.Compression;
using System.Net.Http;
namespace Camero;
internal static class CableSetup {
    internal const string Digest="BC44E8974191A5A2427D6C979E2DAB08DBB09925F3F435DFA2F0BA3E45B6EB90";
    internal static void Verify(byte[] bytes){
        if(Convert.ToHexString(SHA256.HashData(bytes))!=Digest)
            throw new InvalidDataException("Контрольна сума драйвера не збігається. Запуск скасовано.");
    }
    internal static async Task Run(){
        using var http=new HttpClient{Timeout=TimeSpan.FromSeconds(60),MaxResponseContentBufferSize=8*1024*1024};
        var bytes=await http.GetByteArrayAsync("https://download.vb-audio.com/Download_CABLE/VBCABLE_Driver_Pack46.zip");
        Verify(bytes);
        var dir=Directory.CreateTempSubdirectory("Camero-Cable-");
        try{
            using var archive=new ZipArchive(new MemoryStream(bytes));
            archive.ExtractToDirectory(dir.FullName);
            var exe=Path.Combine(dir.FullName,"VBCABLE_Setup_x64.exe");
            using var setup=Process.Start(new ProcessStartInfo(exe){UseShellExecute=true,Verb="runas",WorkingDirectory=dir.FullName})
                ?? throw new IOException("Не вдалося відкрити інсталятор.");
            await setup.WaitForExitAsync();
        }finally{
            try{dir.Delete(true);}catch(IOException){}catch(UnauthorizedAccessException){}
        }
    }
}
