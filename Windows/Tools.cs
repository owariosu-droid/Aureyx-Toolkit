using System;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net.Http;
using System.Security.Cryptography;
using System.Threading;
using System.Threading.Tasks;

namespace Aureyx;
public partial class Studio {
    string ToolDir => Path.Combine(Path.GetDirectoryName(config),"Tools");
    static readonly string[] RequiredTools=["ffmpeg","ffprobe","yt-dlp","deno"];
    string Find(string tool) {
        string local=Path.Combine(ToolDir,tool+".exe");
        if(File.Exists(local))return local;
        return (Environment.GetEnvironmentVariable("PATH")??"").Split(';')
            .Select(s=>s.Trim('"')).Where(Path.IsPathFullyQualified)
            .Select(s=>Path.Combine(s,tool+".exe")).FirstOrDefault(File.Exists);
    }
    async Task Setup(CancellationToken ct){
        Directory.CreateDirectory(ToolDir);
        using var client=new HttpClient{Timeout=TimeSpan.FromMinutes(15)};
        async Task Fetch(string source,string digest,params string[] names){
            if(names.All(t=>Find(t)!=null))return;
            var stage=Directory.CreateTempSubdirectory("Aureyx-setup-");
            string download=Path.Combine(stage.FullName,"package");
            try{
                Status.Text="Downloading "+names[0]+"…";
                using var limit=CancellationTokenSource.CreateLinkedTokenSource(ct);
                limit.CancelAfter(TimeSpan.FromMinutes(15));
                using var response=await client.GetAsync("https://github.com/"+source,HttpCompletionOption.ResponseHeadersRead,limit.Token);
                response.EnsureSuccessStatusCode();
                await using(var input=await response.Content.ReadAsStreamAsync(limit.Token))
                await using(var output=File.Create(download)){
                    byte[] buffer=new byte[131072];
                    int n;long shown=-1;
                    while((n=await input.ReadAsync(buffer,limit.Token))>0){
                        await output.WriteAsync(buffer.AsMemory(0,n),limit.Token);
                        if(output.Length>512L*1024*1024)throw new InvalidDataException("Download too large.");
                        long mb=output.Length/1048576;
                        if(mb!=shown){shown=mb;Status.Text=$"Downloading {names[0]}… {mb} MB";}
                    }
                }
                Status.Text="Verifying "+names[0]+"…";
                await using(var file=File.OpenRead(download)){
                    var hash=await SHA256.HashDataAsync(file,ct);
                    if(!hash.SequenceEqual(Convert.FromHexString(digest)))throw new InvalidDataException("Checksum mismatch. Download rejected.");
                }
                await Task.Run(()=>{
                    using var zip=source.EndsWith(".zip")?ZipFile.OpenRead(download):null;
                    foreach(var name in names){
                        ct.ThrowIfCancellationRequested();
                        var exe=name+".exe";
                        var dest=Path.Combine(ToolDir,exe);
                        var temp=dest+"."+Guid.NewGuid()+".tmp";
                        try{
                            if(zip==null)File.Copy(download,temp);
                            else zip.Entries.Single(e=>e.Name==exe).ExtractToFile(temp);
                            File.Move(temp,dest,true);
                        }finally{File.Delete(temp);}
                    }
                },ct);
            }catch(Exception e) when(!ct.IsCancellationRequested){
                throw new Exception(names[0]+" setup failed. "+e.Message+" Retry Set up tools.");
            }finally{stage.Delete(true);}
        }
        await Fetch("GyanD/codexffmpeg/releases/download/9.1/ffmpeg-9.1-essentials_build.zip","b9bbbb3acece000cbeec994f856649354e52c773807841e78908374b24d658fd","ffmpeg","ffprobe");
        await Fetch("yt-dlp/yt-dlp/releases/download/2026.12.12/yt-dlp.exe","4ecf269cf8d492df9a1e5c8b52658a2b531bb18cb7739045229707fa3d8c76b6","yt-dlp");
        await Fetch("denoland/deno/releases/download/v2.9.9/deno-x86_64-pc-windows-msvc.zip","efdeb5d780faba02b4af2dddaaae6b360c188f97f0e43774df56e0240b7aeade","deno");
        foreach(var name in RequiredTools)await Execute(name,[name.StartsWith("ff")?"-version":"--version"],ct);
        Status.Text="Ready. FFmpeg, FFprobe, yt-dlp and Deno verified.";
    }
}
