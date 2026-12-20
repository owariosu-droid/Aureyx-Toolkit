using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Reflection;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Media.Imaging;
using QRCoder;

namespace Aureyx;
public partial class Studio {
    void Share(){
        var deno=Find("deno");
        if(deno==null){Status.Text="Click Set up tools to install Deno first.";return;}
        var paths=Selected();
        if(MessageBox.Show($"Share selected audio ({paths.Length} items selected) and allow uploads to Wi-Fi Inbox for up to 15 minutes? Anyone on your network with the link can transfer files. Use trusted Wi-Fi only. HTTP is unencrypted.","Wi-Fi Transfer",MessageBoxButton.OKCancel)!=MessageBoxResult.OK)return;
        var dir=Directory.CreateTempSubdirectory("Aureyx-WiFi-");
        using var proc=new Process();
        bool started=false;
        try{
            var script=Path.Combine(dir.FullName,"transfer.js");
            using(var resource=Assembly.GetExecutingAssembly().GetManifestResourceStream("transfer.js"))
            using(var output=File.Create(script))resource.CopyTo(output);
            proc.StartInfo=new ProcessStartInfo(deno){
                UseShellExecute=false,CreateNoWindow=true,RedirectStandardInput=true,RedirectStandardOutput=true,
                StandardOutputEncoding=Encoding.UTF8,StandardInputEncoding=new UTF8Encoding(false),
                ArgumentList={"run","--no-config","--no-prompt","--allow-net","--allow-read","--allow-write","--allow-sys=networkInterfaces",script}
            };
            var panel=new StackPanel{Margin=new Thickness(24)};
            var win=new Window{Owner=this,Title="Wi-Fi Transfer",Width=495,SizeToContent=SizeToContent.Height,WindowStartupLocation=WindowStartupLocation.CenterOwner,Background=Background,Foreground=Foreground,Content=panel};
            var note=new TextBlock{Text="Starting…",TextWrapping=TextWrapping.Wrap,Margin=new Thickness(0,10,0,10)};
            var image=new Image{Width=260,Height=260};
            RenderOptions.SetBitmapScalingMode(image,BitmapScalingMode.NearestNeighbor);
            var link=new TextBox{IsReadOnly=true,TextWrapping=TextWrapping.Wrap};
            var next=new Button{Content="Try another network",Visibility=Visibility.Collapsed};
            var stop=new Button{Content="Stop sharing"};
            var urls=new List<string>();
            int index=0;
            void Display(){
                link.Text=urls[index];
                using var qr=new QRCodeGenerator();
                using var matrix=qr.CreateQrCode(link.Text,QRCodeGenerator.ECCLevel.M);
                using var code=new PngByteQRCode(matrix);
                using var stream=new MemoryStream(code.GetGraphic(8));
                var bitmap=new BitmapImage();
                bitmap.BeginInit();bitmap.CacheOption=BitmapCacheOption.OnLoad;bitmap.StreamSource=stream;bitmap.EndInit();
                image.Source=bitmap;
            }
            next.Click+=(_,_)=>{index=(index+1)%urls.Count;Display();};
            stop.Click+=(_,_)=>win.Close();
            panel.Children.Add(new TextBlock{Text="Scan with iPhone Camera",FontSize=23,Margin=new Thickness(0,0,0,16)});
            foreach(var element in new UIElement[]{image,link,next,note,stop})panel.Children.Add(element);
            win.Loaded+=async (_,_)=>{
                try{
                    proc.Start();started=true;
                    await proc.StandardInput.WriteLineAsync(JsonSerializer.Serialize(new{paths,folder=prefs.Root}));
                    while(await proc.StandardOutput.ReadLineAsync() is string line){
                        if(!win.IsVisible)return;
                        if(line.StartsWith("URL ")){
                            urls.Add(line[4..]);Display();
                            if(urls.Count>1)next.Visibility=Visibility.Visible;
                            note.Text="15 minutes · Save to "+Path.Combine(prefs.Root,"Wi-Fi Inbox");
                        }
                        if(line.StartsWith("FILE ")){Remember([line[5..]]);RefreshList();note.Text="Received "+Path.GetFileName(line[5..]);}
                        if(line.StartsWith("ERROR ")){note.Text=line[6..];return;}
                    }
                    image.Source=null;link.Clear();next.Visibility=Visibility.Collapsed;
                    note.Text=urls.Count==0?"Check Deno 2 and network permissions.":"Session ended.";
                }catch(Exception e){note.Text=e.Message;}
            };
            win.ShowDialog();
        }finally{
            if(started && !proc.HasExited){proc.StandardInput.Close();if(!proc.WaitForExit(1500))proc.Kill(true);}
            dir.Delete(true);
        }
    }
}
