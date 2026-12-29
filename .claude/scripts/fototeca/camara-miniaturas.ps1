param(
  [Parameter(Mandatory)][string]$Lista,   # csv con id,ruta (fotos JPG de la cámara)
  [Parameter(Mandatory)][string]$Out,     # deja g\<id>.jpg (1400 px) y m\<id>.jpg (420 px), ya derechas
  [int]$Parte = 0, [int]$De = 1           # para repartir el trabajo entre varios procesos
)
# Solo LEE los originales. Usa la vista previa grande que la Nikon guarda dentro del JPG (rápido) y, si no
# está, la foto completa. Endereza según el EXIF. Mide la nitidez para elegir la mejor toma de cada ráfaga.
# Retomable: se salta las que ya existen. Escribe medidas-<parte>.csv: id,nitidez,quemada,vec
$ErrorActionPreference = 'Stop'
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System; using System.IO; using System.Text; using System.Drawing; using System.Drawing.Imaging; using System.Drawing.Drawing2D; using System.Globalization;
public static class Cam {
  static uint U(byte[] b,int p,bool le){ return le ? BitConverter.ToUInt32(b,p) : (uint)((b[p]<<24)|(b[p+1]<<16)|(b[p+2]<<8)|b[p+3]); }
  static int S(byte[] b,int p,bool le){ return le ? BitConverter.ToUInt16(b,p) : (b[p]<<8)|b[p+1]; }
  static byte[] Previa(string src){
    using(var f=new FileStream(src,FileMode.Open,FileAccess.Read,FileShare.ReadWrite,4096)){
      byte[] b=new byte[98304]; int len=f.Read(b,0,b.Length), m=-1;
      for(int i=0;i<len-4;i++) if(b[i]=='M'&&b[i+1]=='P'&&b[i+2]=='F'&&b[i+3]==0){m=i+4;break;}
      if(m<0) return null; bool le=b[m]=='I'; int ifd=m+(int)U(b,m+4,le), n=S(b,ifd,le), ent=-1, cnt=0;
      for(int k=0;k<n;k++){ int p=ifd+2+12*k; if(S(b,p,le)==0xB002){ cnt=(int)U(b,p+4,le)/16; ent=m+(int)U(b,p+8,le);} }
      if(ent<0) return null; long bo=0; uint bs=0;
      for(int k=1;k<cnt;k++){ uint sz=U(b,ent+16*k+4,le), of=U(b,ent+16*k+8,le); if(of!=0&&sz>bs){bs=sz;bo=m+of;} }
      if(bs<200000) return null; f.Position=bo; byte[] d=new byte[bs]; int g=0,r; while(g<bs&&(r=f.Read(d,g,(int)bs-g))>0) g+=r;
      return (g==bs&&d[0]==0xFF&&d[1]==0xD8)?d:null; } }
  static Bitmap Achicar(Image im,int lado){ double k=Math.Min(1.0,(double)lado/Math.Max(im.Width,im.Height)); int w=Math.Max(1,(int)(im.Width*k)),h=Math.Max(1,(int)(im.Height*k));
    var bm=new Bitmap(w,h,PixelFormat.Format24bppRgb); using(var g=Graphics.FromImage(bm)){ g.InterpolationMode=InterpolationMode.HighQualityBicubic; g.DrawImage(im,0,0,w,h);} return bm; }
  static void Guardar(Bitmap b,string p,long q){ ImageCodecInfo c=null; foreach(var x in ImageCodecInfo.GetImageEncoders()) if(x.MimeType=="image/jpeg") c=x;
    var e=new EncoderParameters(1); e.Param[0]=new EncoderParameter(System.Drawing.Imaging.Encoder.Quality,q); b.Save(p+".tmp",c,e); File.Move(p+".tmp",p); }
  static double[] Gris(Bitmap b){ var d=b.LockBits(new Rectangle(0,0,b.Width,b.Height),ImageLockMode.ReadOnly,PixelFormat.Format24bppRgb); byte[] r=new byte[d.Stride*b.Height];
    System.Runtime.InteropServices.Marshal.Copy(d.Scan0,r,0,r.Length); b.UnlockBits(d); var o=new double[b.Width*b.Height];
    for(int y=0;y<b.Height;y++) for(int x=0;x<b.Width;x++){ int i=y*d.Stride+3*x; o[y*b.Width+x]=0.114*r[i]+0.587*r[i+1]+0.299*r[i+2]; } return o; }
  public static string Procesar(string src,string grande,string mini){
    int ori=1; using(var fs=new FileStream(src,FileMode.Open,FileAccess.Read,FileShare.ReadWrite)) using(var im=Image.FromStream(fs,false,false)){ try{ ori=BitConverter.ToUInt16(im.GetPropertyItem(0x112).Value,0);}catch{} }
    byte[] p=Previa(src); Bitmap g; using(var ms=new MemoryStream(p!=null?p:File.ReadAllBytes(src))) using(var im=Image.FromStream(ms)) g=Achicar(im,1400);
    if(ori==3) g.RotateFlip(RotateFlipType.Rotate180FlipNone); else if(ori==6) g.RotateFlip(RotateFlipType.Rotate90FlipNone); else if(ori==8) g.RotateFlip(RotateFlipType.Rotate270FlipNone);
    var q=Gris(g); int W=g.Width,H=g.Height; double s=0,s2=0; long n=0; long quem=0;
    for(int y=1;y<H-1;y++) for(int x=1;x<W-1;x++){ int i=y*W+x; double l=4*q[i]-q[i-1]-q[i+1]-q[i-W]-q[i+W]; s+=l; s2+=l*l; n++; if(q[i]>250||q[i]<5) quem++; }
    double nit=s2/n-(s/n)*(s/n); var sb=new StringBuilder();
    using(var c=new Bitmap(16,16,PixelFormat.Format24bppRgb)){ using(var gr=Graphics.FromImage(c)){ gr.InterpolationMode=InterpolationMode.HighQualityBilinear; gr.DrawImage(g,0,0,16,16);} foreach(double v in Gris(c)) sb.Append(((int)v).ToString("x2")); }
    if(!File.Exists(mini)) using(var m=Achicar(g,420)) Guardar(m,mini,78L);
    if(!File.Exists(grande)) Guardar(g,grande,82L); g.Dispose();
    return nit.ToString("0.0",CultureInfo.InvariantCulture)+","+((double)quem/n).ToString("0.000",CultureInfo.InvariantCulture)+","+sb; }
}
'@
[void][IO.Directory]::CreateDirectory("$Out\g"); [void][IO.Directory]::CreateDirectory("$Out\m")
$log = "$Out\medidas-$Parte.csv"; if (-not (Test-Path $log)) { 'id,nitidez,quemada,vec' | Out-File $log -Encoding utf8 }
$ya = @{}; Import-Csv $log | ForEach-Object { $ya[$_.id] = 1 }
$i = -1; $ok = 0; $mal = 0
foreach ($r in Import-Csv $Lista) {
  $i++; if ($i % $De -ne $Parte -or $ya[$r.id]) { continue }
  try { $x = [Cam]::Procesar($r.ruta, "$Out\g\$($r.id).jpg", "$Out\m\$($r.id).jpg"); "$($r.id),$x" | Out-File $log -Append -Encoding utf8; $ok++ }
  catch { $mal++; "ERROR $($r.id): $($_.Exception.InnerException.Message)" }
}
"parte $Parte lista: $ok bien, $mal con error"
