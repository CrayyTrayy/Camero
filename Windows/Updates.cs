using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using System.Diagnostics;
using System.Net.Http;
using System.Security.Cryptography;
using System.Text.Json;
namespace Camero;
public sealed partial class MainWindow {
    const string Repository="CrayyTrayy/Camero", InstallerName="Camero-Setup-x64-UsbDk.exe";
    static readonly HttpClient github=new(){Timeout=TimeSpan.FromMinutes(6)};
    static readonly string disabled=Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Camero","no-update-check");
    static readonly Version current=typeof(MainWindow).Assembly.GetName().Version!;
    record ReleaseInfo(string Tag,string Notes,long Bytes,string Digest,int Build){
        public string Label=>Build>0?$"{Tag} · збірка {Build}":Tag;
    }
    static string Installed=>$"Camero {current.ToString(3)} · збірка {current.Revision}";
    ReleaseInfo? pending;
    bool updating,exited;
    string updateMessage=Installed;
    TextBlock? updateText;
    void StatusUpdate(string message){
        updateMessage=message;
        if(exited)return;
        if(updateText!=null)updateText.Text=message;
        UpdateNotice.Text=message;
    }
    void UpdateControls(){
        var group=new StackPanel{Spacing=9};
        updateText=Text(updateMessage);group.Children.Add(updateText);
        if(pending is {} info){
            group.Children.Add(Text(System.Text.RegularExpressions.Regex.Replace(info.Notes,"<!-- (?:android|windows)-build:[0-9]+ -->","").Trim()));
            group.Children.Add(ButtonFor("Оновити до "+info.Label,()=>DownloadSetup(info),"Завантажити та запустити інсталятор",true));
        }
        group.Children.Add(ButtonFor("Перевірити оновлення",()=>CheckRelease(false)));
        group.Children.Add(ButtonFor("Автоперевірка · "+(File.Exists(disabled)?"ні":"так"),()=>{
            try{
                if(File.Exists(disabled))File.Delete(disabled);
                else{Directory.CreateDirectory(Path.GetDirectoryName(disabled)!);File.WriteAllText(disabled,"1");}
                Render();
            }catch(Exception){StatusUpdate("Не вдалося зберегти налаштування");}
        }));
        Cards.Children.Add(Card(group));
    }
    internal static Version ReleaseVersion(string tag,string notes){
        var marker=System.Text.RegularExpressions.Regex.Match(notes,@"<!--\s*windows-build:([0-9]+)\s*-->");
        int build=marker.Success?int.Parse(marker.Groups[1].Value):0;
        if(build>65534)throw new InvalidDataException();
        return Version.Parse(tag[1..]+"."+build);
    }
    internal static async Task<(string Tag,string Notes,long Bytes,string Digest,int Build)?> Latest(Version installed){
        using var request=new HttpRequestMessage(HttpMethod.Get,"https://api.github.com/repos/"+Repository+"/releases/latest");
        request.Headers.UserAgent.ParseAdd("Camero-Windows/1");
        request.Headers.CacheControl=new System.Net.Http.Headers.CacheControlHeaderValue{NoCache=true};
        using var limit=new CancellationTokenSource(TimeSpan.FromSeconds(15));
        using var response=await github.SendAsync(request,limit.Token);
        response.EnsureSuccessStatusCode();
        using var doc=JsonDocument.Parse(await response.Content.ReadAsByteArrayAsync(limit.Token));
        var root=doc.RootElement;
        string tag=root.GetProperty("tag_name").GetString()!;
        if(root.GetProperty("draft").GetBoolean()||root.GetProperty("prerelease").GetBoolean()||
           !System.Text.RegularExpressions.Regex.IsMatch(tag,@"^v\d+\.\d+\.\d+$"))throw new InvalidDataException();
        string notes=root.GetProperty("body").GetString()??"";
        var version=ReleaseVersion(tag,notes);
        if(version<=installed)return null;
        var asset=root.GetProperty("assets").EnumerateArray().Single(a=>a.GetProperty("name").GetString()==InstallerName);
        long size=asset.GetProperty("size").GetInt64();
        string digest=asset.GetProperty("digest").GetString()!;
        if(size<=0||size>500000000||asset.GetProperty("state").GetString()!="uploaded"||
           !System.Text.RegularExpressions.Regex.IsMatch(digest,"^sha256:[a-f0-9]{64}$"))throw new InvalidDataException();
        return(tag,notes,size,digest[7..],version.Revision);
    }
    async void CheckRelease(bool automatic){
        if(updating||exited||(automatic&&File.Exists(disabled)))return;
        updating=true;InstallBanner.IsEnabled=false;StatusUpdate("Перевірка GitHub…");
        try{
            var item=await Latest(current);
            if(exited)return;
            pending=item is {} r?new(r.Tag,r.Notes,r.Bytes,r.Digest,r.Build):null;
            StatusUpdate(pending==null?Installed+" · актуальна":"Доступне оновлення "+pending.Label);
            UpdateBanner.Visibility=pending==null?Visibility.Collapsed:Visibility.Visible;
            Title=pending==null?"Camero Studio":"Camero Studio · "+updateMessage;
        }catch(Exception){StatusUpdate("Не вдалося перевірити оновлення. Перевірте доступ до GitHub.");}
        finally{updating=false;if(!exited){InstallBanner.IsEnabled=true;if(section==3)Render();}}
    }
    async void DownloadSetup(ReleaseInfo release){
        if(updating||exited)return;
        if(vm.Recording||vm.link.Connected!=""){StatusUpdate("Зупиніть запис і від’єднайте телефон перед оновленням");return;}
        updating=true;InstallBanner.IsEnabled=false;LaterBanner.IsEnabled=false;
        string path=Path.Combine(Path.GetTempPath(),"Camero-"+Guid.NewGuid().ToString("N")+".exe");
        bool started=false;
        try{
            StatusUpdate("Завантаження…");
            using var timeout=new CancellationTokenSource(TimeSpan.FromMinutes(6));
            var ct=timeout.Token;
            using var response=await github.GetAsync("https://github.com/"+Repository+"/releases/download/"+release.Tag+"/"+InstallerName,HttpCompletionOption.ResponseHeadersRead,ct);
            response.EnsureSuccessStatusCode();
            await using var source=await response.Content.ReadAsStreamAsync(ct);
            using var hash=IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            long total=0,percent=-1;
            await using(var output=new FileStream(path,FileMode.CreateNew,FileAccess.Write,FileShare.None,65536,true)){
                byte[] block=new byte[65536];
                int count;
                while((count=await source.ReadAsync(block,ct))>0){
                    total+=count;
                    if(total>release.Bytes||exited)throw new InvalidDataException();
                    hash.AppendData(block,0,count);
                    await output.WriteAsync(block.AsMemory(0,count),ct);
                    if(percent!=total*100/release.Bytes){percent=total*100/release.Bytes;StatusUpdate("Завантажено "+percent+" %");}
                }
            }
            if(total!=release.Bytes||!Convert.ToHexString(hash.GetHashAndReset()).Equals(release.Digest,StringComparison.OrdinalIgnoreCase))throw new InvalidDataException();
            if(exited||vm.Recording||vm.link.Connected!=""){StatusUpdate("Повторіть після зупинки передачі");return;}
            started=Process.Start(new ProcessStartInfo(path){UseShellExecute=true,Verb="runas"})!=null;
            if(started)Close();else StatusUpdate("Інсталятор не запущено");
        }catch(InvalidDataException){StatusUpdate("Перевірку інсталятора не пройдено");}
        catch(Exception){StatusUpdate("Оновлення скасовано або GitHub недоступний");}
        finally{
            updating=false;
            if(!exited){InstallBanner.IsEnabled=true;LaterBanner.IsEnabled=true;}
            if(!started)try{File.Delete(path);}catch(IOException){}catch(UnauthorizedAccessException){}
        }
    }
}
