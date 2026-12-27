using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using System.Windows.Threading;
using System.IO;
using System.Diagnostics;
using System.Collections.Generic;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using System.Text.Json;
using System.Globalization;
using Microsoft.Win32;

namespace Aureyx;

public class Settings {
    public string Root {get;set;} = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile),"Downloads","Aureyx");
    public string Wallpaper {get;set;} = "";
    public List<string> Tracks {get;set;} = new();
    public int SizeMode {get;set;}=1;
    public bool ClipboardEnabled {get;set;}
}

public partial class Studio : Window {
    const string Media = "Media|*.mp3;*.mp4;*.m4a;*.aac;*.wav;*.flac;*.ogg;*.opus;*.webm;*.mov;*.mkv;*.avi;*.wma;*.m4v";
    readonly string config = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData),"Aureyx","library.json");
    Settings prefs = new();
    string links="", sources="", last="";
    int tab=-1;
    string[] removed=[];
    CancellationTokenSource active;
    readonly DispatcherTimer timer = new(){Interval=TimeSpan.FromSeconds(2)};
    static readonly CultureInfo inv=CultureInfo.InvariantCulture;
    [STAThread]
    public static int Main(string[] args) {
        try {
            var app=new Application();
            var window=new Studio(args.Contains("--test"));
            if(args.Contains("--test")){
                window.Loaded+=async (_,_)=>{
                    try{app.Shutdown(await window.Test());}
                    catch(Exception ex){File.WriteAllText("failure.txt",ex.ToString());app.Shutdown(1);}
                };
            }
            return app.Run(window);
        } catch(Exception e) {
            if(args.Contains("--test")) File.WriteAllText("failure.txt",e.ToString());
            else MessageBox.Show(e.Message,"Aureyx Toolkit");
            return 1;
        }
    }
    public Studio(bool test) {
        InitializeComponent();
        if(test) config=Path.Combine(Path.GetTempPath(),Guid.NewGuid().ToString(),"library.json");
        if(File.Exists(config)) prefs=JsonSerializer.Deserialize<Settings>(File.ReadAllText(config)) ?? new();
        Profile.SelectedIndex=Math.Clamp(prefs.SizeMode,0,2);
        void Hint(){
            bool small=Profile.SelectedIndex==0;
            Profile.IsEnabled=Format.SelectedIndex<3;
            SizeHint.Text=!Profile.IsEnabled?"Lossless · larger files":Profile.SelectedIndex==2?"Previous encoding settings":Format.SelectedIndex==1?(small?"Up to 720p · H.264":"Up to 1080p · H.264"):(small?"128 kbps · ~1 MB/min":"192 kbps · ~1.4 MB/min");
        }
        Profile.SelectionChanged+=(_,_)=>Hint();
        Format.SelectionChanged+=(_,_)=>Hint();
        Hint();
        Folder.Text=prefs.Root;
        Watch.IsChecked=prefs.ClipboardEnabled;
        Wallpaper();
        WiFi.Click+=(_,_)=>Safe(Share);
        Download.Click+=(_,_)=>Select(0);
        ConvertTab.Click+=(_,_)=>Select(1);
        Library.Click+=(_,_)=>Select(2);
        Search.TextChanged+=(_,_)=>RefreshList();
        Browse.Click+=(_,_)=>Pick(false);
        Add.Click+=(_,_)=>Pick(true);
        Paste.Click+=(_,_)=>Safe(()=>Input.Text=Clipboard.GetText());
        OpenFolder.Click+=(_,_)=>Safe(()=>{Directory.CreateDirectory(prefs.Root); Launch(prefs.Root);});
        Destination.Click+=(_,_)=>{var d=new OpenFolderDialog(); if(d.ShowDialog()==true){Folder.Text=prefs.Root=d.FolderName;Save();}};
        Wall.Click+=(_,_)=>{
            var d=new OpenFileDialog{Filter="Artwork|*.jpg;*.jpeg;*.png;*.bmp"};
            if(d.ShowDialog()==true){prefs.Wallpaper=d.FileName;Wallpaper();Save();}
        };
        Play.Click+=(_,_)=>OpenSelected(false);
        Files.MouseDoubleClick+=(_,_)=>OpenSelected(false);
        ShowFile.Click+=(_,_)=>OpenSelected(true);
        Remove.Click+=(_,_)=>Forget();
        Undo.Click+=(_,_)=>{Remember(removed);removed=[];RefreshList();};
        Copy.Click+=async (_,_)=>{
            var paths=Selected();
            var d=new OpenFolderDialog();
            if(paths.Length==0 || d.ShowDialog()!=true)return;
            string target=d.FolderName;
            await Work(async ct=>{
                int count=0;
                foreach(string file in paths){
                    ct.ThrowIfCancellationRequested();
                    try{await Task.Run(()=>File.Copy(file,Path.Combine(target,Path.GetFileName(file)),false));count++;}
                    catch(Exception e) when(e is IOException or UnauthorizedAccessException){}
                }
                Status.Text=$"Copied {count} of {paths.Length}. Existing and unavailable files skipped.";
            });
        };
        Updates.Click+=(_,_)=>Launch("https://github.com/owariosu-droid/Aureyx-Toolkit/releases");
        Tools.Click+=async (_,_)=>{
            if(RequiredTools.Any(t=>Find(t)==null) && MessageBox.Show("Download missing tools from GitHub into your user folder? Aureyx checks SHA-256 for FFmpeg, yt-dlp and Deno. No administrator access needed.","Set up tools",MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return;
            await Work(Setup);
        };
        Run.Click+=async (_,_)=>await Work(ProcessBatch);
        Cancel.Click+=(_,_)=>active?.Cancel();
        Closing+=(_,e)=>{if(active!=null){e.Cancel=true;Status.Text="Cancel or finish the current job before closing."; }else Save();};
        PreviewDragOver+=(_,e)=>{e.Effects=active==null?DragDropEffects.Copy:DragDropEffects.None;e.Handled=true;};
        PreviewDrop+=(_,e)=>{
            e.Handled=true;
            if(active!=null)return;
            if(e.Data.GetData(DataFormats.FileDrop) is string[] paths){Select(1);Input.Text=string.Join("\n",paths);}
            else if(e.Data.GetData(DataFormats.UnicodeText) is string text){Select(0);Input.Text=text;}
        };
        timer.Tick+=(_,_)=>{
            if(!IsActive || tab!=0 || active!=null || Watch.IsChecked!=true || Input.Text.Length!=0)return;
            try{var value=Clipboard.GetText().Trim();if(value!=last && Web(value)){last=value;Input.Text=value;}}catch{}
        };
        Select(0);
        if(!test)timer.Start();
        if(RequiredTools.Any(t=>Find(t)==null))Status.Text="Use Set up tools to install missing media tools. No WinGet required.";
    }
    void Safe(Action a){try{a();}catch(Exception e){Status.Text=e.Message;}}
    void Save()=>Safe(()=>{
        prefs.SizeMode=Profile.SelectedIndex;
        prefs.ClipboardEnabled=Watch.IsChecked==true;
        Directory.CreateDirectory(Path.GetDirectoryName(config));
        File.WriteAllText(config+".tmp",JsonSerializer.Serialize(prefs));
        File.Move(config+".tmp",config,true);
    });
    void Wallpaper()=>Safe(()=>{if(File.Exists(prefs.Wallpaper))Art.Source=new BitmapImage(new Uri(prefs.Wallpaper));});
    void Select(int index){
        if(tab==0)links=Input.Text;
        if(tab==1)sources=Input.Text;
        tab=index;
        Heading.Text=index==0?"Download":index==1?"Convert":"Library";
        foreach(var b in new[]{Download,ConvertTab,Library})b.Background=new SolidColorBrush(b.Content.ToString()==Heading.Text?Color.FromRgb(189,38,80):Color.FromRgb(65,51,72));
        Lib.Visibility=index==2?Visibility.Visible:Visibility.Collapsed;
        Form.Visibility=index==2?Visibility.Collapsed:Visibility.Visible;
        Browse.Visibility=index==1?Visibility.Visible:Visibility.Collapsed;
        Paste.Visibility=Playlist.Visibility=Watch.Visibility=index==0?Visibility.Visible:Visibility.Collapsed;
        Prompt.Text=index==0?"Paste links, one per line":"Drop local files here or browse";
        Input.Text=index==0?links:sources;
        Run.Content=Heading.Text;
        if(index==2)RefreshList();
    }
    void Pick(bool library){
        var d=new OpenFileDialog{Filter=Media,Multiselect=true};
        if(d.ShowDialog()!=true)return;
        if(library){Remember(d.FileNames);RefreshList();}
        else Input.Text=string.Join("\n",d.FileNames);
    }
    void Remember(IEnumerable<string> items){
        prefs.Tracks=items.Concat(prefs.Tracks).Distinct(StringComparer.OrdinalIgnoreCase).ToList();Save();
    }
    void RefreshList(){
        Files.Items.Clear();
        foreach(var path in prefs.Tracks.Where(p=>p.Contains(Search.Text,StringComparison.OrdinalIgnoreCase)))
            Files.Items.Add(new ListBoxItem{Tag=path,Content=Path.GetFileName(path),ToolTip=path,Padding=new Thickness(7)});
    }
    string[] Selected()=>Files.SelectedItems.Cast<ListBoxItem>().Select(i=>(string)i.Tag).ToArray();
    void Forget(){
        if(Selected().Length==0)return;
        removed=Selected();prefs.Tracks.RemoveAll(p=>removed.Contains(p));Save();RefreshList();
        Status.Text="Removed from Library. Files unchanged.";
    }
    void Launch(string path)=>Safe(()=>Process.Start(new ProcessStartInfo(path){UseShellExecute=true}));
    void OpenSelected(bool reveal){
        var p=Selected().FirstOrDefault();
        if(p==null || !File.Exists(p)){Status.Text="Select an available file.";return;}
        if(reveal)Safe(()=>Process.Start("explorer.exe","/select,\""+p+"\""));
        else if(Media.Split('|')[1].Split(';').Contains("*"+Path.GetExtension(p),StringComparer.OrdinalIgnoreCase))Launch(p);
    }
    async Task Work(Func<CancellationToken,Task> job){
        if(active!=null)return;
        active=new();
        Run.IsEnabled=Tools.IsEnabled=Copy.IsEnabled=Destination.IsEnabled=false;
        Progress.IsIndeterminate=Cancel.IsEnabled=true;
        try{await job(active.Token);}
        catch(OperationCanceledException){Status.Text="Cancelled.";}
        catch(Exception e){Status.Text=e.Message;}
        finally{active.Dispose();active=null;Run.IsEnabled=Tools.IsEnabled=Copy.IsEnabled=Destination.IsEnabled=true;Progress.IsIndeterminate=Cancel.IsEnabled=false;RefreshList();}
    }
    async Task Execute(string tool,List<string> args,CancellationToken ct,Action<string> onLine=null){
        ct.ThrowIfCancellationRequested();
        var info=new ProcessStartInfo(Find(tool)??throw new Exception("Missing "+tool+". Use Set up tools or install it on PATH.")){
            UseShellExecute=false,CreateNoWindow=true,RedirectStandardError=true,RedirectStandardOutput=true,StandardOutputEncoding=System.Text.Encoding.UTF8};
        info.Environment["PATH"]=ToolDir+";"+Environment.GetEnvironmentVariable("PATH");
        foreach(var arg in args)info.ArgumentList.Add(arg);
        using var proc=Process.Start(info);
        using var registration=ct.Register(()=>{try{proc.Kill(true);}catch(InvalidOperationException){}});
        var errors=proc.StandardError.ReadToEndAsync();
        while(await proc.StandardOutput.ReadLineAsync() is string line){
            Status.Text=line;onLine?.Invoke(line);
        }
        await proc.WaitForExitAsync();
        var err=(await errors).Trim();
        ct.ThrowIfCancellationRequested();
        if(proc.ExitCode!=0)throw new Exception(err.Length>0?err.Substring(Math.Max(0,err.Length-500)):tool+" failed. "+Status.Text);
    }
    static bool Web(string value)=>Uri.TryCreate(value,UriKind.Absolute,out var uri) && uri.Scheme is "https" or "http" && uri.UserInfo=="";
    static double Seconds(string text){
        if(string.IsNullOrWhiteSpace(text))return 0;
        if(double.TryParse(text,NumberStyles.AllowDecimalPoint,inv,out double n)&&double.IsFinite(n)&&n>=0)return n;
        throw new Exception("Enter non-negative seconds for trim times.");
    }
    static string XPost(string link){
        if(!Uri.TryCreate(link,UriKind.Absolute,out var u) ||
           !System.Text.RegularExpressions.Regex.IsMatch(u.IdnHost,@"^(?:(?:mobile|www|m)\.)?(?:x|twitter)\.com$"))return null;
        var match=System.Text.RegularExpressions.Regex.Match(u.AbsolutePath,@"^/(?:i/web|[a-zA-Z0-9_]+)/status/([0-9]+(?:/video/[1-9][0-9]*)?)/?$");
        return match.Success?"https://x.com/i/status/"+match.Groups[1].Value:null;
    }
    static bool MissingClip(string message)=>System.Text.RegularExpressions.Regex.IsMatch(message,
        @"Video #[0-9]+ is unavailable|Media #[0-9]+ is not a video|No video could be found|No video formats found|No downloadable video|No formats found",
        System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    async Task ProcessBatch(CancellationToken ct){
        bool download=tab==0, playlist=Playlist.IsChecked==true, normalize=Normalize.IsChecked==true, tags=Tags.IsChecked==true;
        var inputs=Input.Text.Split(['\r','\n'],StringSplitOptions.RemoveEmptyEntries|StringSplitOptions.TrimEntries).Distinct().ToArray();
        if(inputs.Length==0)throw new Exception("Add a link or file first.");
        var format=((ComboBoxItem)Format.SelectedItem).Content.ToString().ToLowerInvariant();
        bool video=format=="mp4";
        bool optimize=Profile.SelectedIndex!=2 && (video || format=="mp3" || format=="m4a");
        bool compact=Profile.SelectedIndex==0;
        string rate=compact?"128K":"192K";
        int w=compact?1280:1920,h=compact?720:1080;
        string suffix=optimize?(compact?" Compact":" Balanced"):"";
        var start=Seconds(Start.Text);var end=Seconds(End.Text);
        if(End.Text.Length>0 && end<=start)throw new Exception("End must be after start.");
        var root=Path.Combine(prefs.Root,video?"Videos":"Music");
        Directory.CreateDirectory(root);
        var options=new List<string>();
        if(start>0)options.AddRange(["-ss",start.ToString(inv)]);
        if(end>0)options.AddRange(["-t",(end-start).ToString(inv)]);
        if(normalize)options.AddRange(["-af","loudnorm=I=-16:TP=-1.5:LRA=11"]);
        if(video)options.AddRange(["-map","0:V:0","-map","0:a:0?","-c:v","libx264","-pix_fmt","yuv420p","-movflags","+faststart","-c:a","aac"]);
        else {
            options.AddRange(["-map","0:a:0"]);
            if(optimize)options.AddRange(["-b:a",rate]);
            else if(format=="mp3")options.AddRange(["-b:a","320k"]);
            if(tags && format is "mp3" or "flac" or "m4a")options.AddRange(["-map","0:disp:attached_pic?","-c:v","copy"]);
        }
        if(video && optimize)options.AddRange(["-crf",compact?"28":"24","-preset","fast","-b:a",compact?"96k":"128k","-vf",$"scale=w='min(iw,if(gt(iw,ih),{w},{h}))':h='min(ih,if(gt(iw,ih),{h},{w}))':force_original_aspect_ratio=decrease:force_divisible_by=2"]);
        options.AddRange(["-map_metadata",tags?"0":"-1"]);
        int done=0;
        foreach(var input in inputs){
            ct.ThrowIfCancellationRequested();
            Status.Text="Preparing "+input;
            async Task Encode(string file){
                var name=Path.GetFileNameWithoutExtension(file);
                if(options.Contains("-ss")||end>0)name+=$" [{start}-{end}]";
                if(normalize)name+=" normalized";
                var dest=Path.Combine(root,name+suffix+"."+format);
                if(File.Exists(dest)){Remember([dest]);return;}
                var tmp=Path.Combine(root,Guid.NewGuid()+".part."+format);
                try{
                    await Execute("ffmpeg",["-nostdin","-v","error","-n","-i",file,..options,tmp],ct);
                    File.Move(tmp,dest);Remember([dest]);done++;
                }finally{File.Delete(tmp);}
            }
            if(!download){
                if(!Path.IsPathFullyQualified(input)||!File.Exists(input))throw new Exception("Missing file "+input);
                await Encode(input);continue;
            }
            if(!Web(input))throw new Exception("Enter an HTTP or HTTPS link on each line.");
            if(Find("ffmpeg")==null)throw new Exception("Install FFmpeg using Set up tools first.");
            var stage=Directory.CreateTempSubdirectory("Aureyx-");
            try{
                var paths=new List<string>();
                List<string> args=["--ignore-config","--encoding","utf-8","--windows-filenames","--newline","--progress","--no-simulate",playlist?"--yes-playlist":"--no-playlist","-P",stage.FullName,"-o","%(title).100s [%(id)s].%(ext)s","--print","after_move:FILE:%(filepath)s","-f",video?(optimize?$"bv*[height<={h}]+ba/b[height<={h}]/bv*+ba/b/bv":"bv*+ba/b"):"ba/b"];
                if(tags){
                    args.Add("--embed-metadata");
                    if(!video && format!="wav")args.AddRange(["-x","--audio-format",format,"--audio-quality",optimize?rate:"0","--embed-thumbnail"]);
                }
                string post=XPost(input);
                if(post!=null && !playlist)args.AddRange(["--playlist-items","1"]);
                bool embedded=false;
                while(true){
                    ct.ThrowIfCancellationRequested();
                    try{
                        await Execute("yt-dlp",[..args,"--",post??input],ct,line=>{
                            if(line.StartsWith("FILE:") && line[5..].StartsWith(stage.FullName+"\\",StringComparison.OrdinalIgnoreCase))paths.Add(line[5..]);
                        });
                        break;
                    }catch(Exception e) when(post!=null && paths.Count==0 && !ct.IsCancellationRequested && MissingClip(e.Message)){
                        if(post.EndsWith("/video/1")){
                            post=post[..^8];
                            Status.Text="Checking the full X post for the first video…";
                        }else if(!embedded){
                            embedded=true;
                            args.AddRange(["--extractor-args","twitter:api=syndication"]);
                            Status.Text="Checking X's public embedded player…";
                        }else throw new Exception("X did not return a public video. Check the video number or paste the original quoted post. "+e.Message);
                    }
                }
                if(paths.Count==0)throw new Exception("No media returned.");
                foreach(var path in paths){
                    if(!video && start==0 && end==0 && !normalize && tags && Path.GetExtension(path)=="."+format){
                        if(optimize){
                            int bits=0;
                            await Execute("ffprobe",["-v","error","-select_streams","a:0","-show_entries","stream=bit_rate","-of","default=nw=1:nk=1",path],ct,line=>int.TryParse(line,out bits));
                            if(bits<=0 || bits>(compact?129280:193920)){await Encode(path);continue;}
                        }
                        var dest=Path.Combine(root,Path.GetFileNameWithoutExtension(path)+suffix+"."+format);
                        if(!File.Exists(dest)){File.Move(path,dest);done++;}
                        Remember([dest]);
                    }else await Encode(path);
                }
            }finally{stage.Delete(true);}
        }
        Status.Text=$"Saved {done} new files. Matching names skipped.";
    }
    async Task<int> Test(){
        if(XPost("https://mobile.twitter.com/a/status/123/video/1?s=20")!="https://x.com/i/status/123/video/1" ||
            XPost("https://x.com/i/web/status/123/video/2")!="https://x.com/i/status/123/video/2" ||
            XPost("https://example.org/a/status/123")!=null || !MissingClip("ERROR: [twitter] : Video #1 is unavailable") || MissingClip("Login required"))return 6;
        Environment.SetEnvironmentVariable("PATH",Environment.SystemDirectory);
        await Setup(CancellationToken.None);
        if(RequiredTools.Any(t=>!File.Exists(Path.Combine(ToolDir,t+".exe"))))return 5;
        await Setup(CancellationToken.None);
        Select(1);Select(2);Select(0);
        if(!Web("https://youtu.be/example")||Web("file:///c:/video")||Seconds("1.5")!=1.5)return 2;
        var dir=Path.GetDirectoryName(config);
        Directory.CreateDirectory(dir);
        prefs.Root=dir;
        var src=Path.Combine(dir,"test & audio.wav");
        File.Copy("fixture.wav",src);
        Select(1);Input.Text=src;End.Text="0.5";
        await ProcessBatch(CancellationToken.None);
        Select(2);Files.SelectAll();
        string dest=prefs.Tracks.Single();
        Forget();
        if(!File.Exists(dest)||new FileInfo(dest).Length<100||prefs.Tracks.Count!=0||!File.Exists(src))return 3;
        Select(1);Input.Text=src;Profile.SelectedIndex=0;
        await ProcessBatch(CancellationToken.None);
        if(new FileInfo(prefs.Tracks.Single()).Length>=new FileInfo(dest).Length)return 7;
        Select(2);Files.SelectAll();Forget();
        Select(0);
        Input.Text="http://127.0.0.1:18976/fixture.wav";
        End.Text="";
        Tags.IsChecked=false;
        await ProcessBatch(CancellationToken.None);
        if(!File.Exists(prefs.Tracks.Single()))return 4;
        return 0;
    }
}
