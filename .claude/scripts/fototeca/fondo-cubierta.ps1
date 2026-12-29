# Cambia solo el fondo de una cubierta fotografiada desde arriba (la endereza, la gira y le pone piso claro, tejido o verde). Uso: -Out carpeta -Lista 0283,0313
param([string]$Out,[string]$Lista)
Add-Type -AssemblyName System.Drawing
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;using System.Collections.Generic;using System.Drawing;using System.Drawing.Imaging;using System.Runtime.InteropServices;
public static class Mesa{
 public static byte[] Lee(string f,out int w,out int h,out int s){using(var b=new Bitmap(f)){w=b.Width;h=b.Height;var d=b.LockBits(new Rectangle(0,0,w,h),ImageLockMode.ReadOnly,PixelFormat.Format24bppRgb);s=d.Stride;var a=new byte[s*h];Marshal.Copy(d.Scan0,a,0,a.Length);b.UnlockBits(d);return a;}}
 static bool Mad(byte[] a,int i){int B=a[i],G=a[i+1],R=a[i+2];return R>45&&(R-B)>0.24*R&&R>=G;}
 // recta robusta: v = m*u + n con los puntos del borde
 static double[] Recta(List<double[]> p){var r=new Random(7);double bm=0,bn=0;int bc=-1;for(int k=0;k<900;k++){var a=p[r.Next(p.Count)];var b=p[r.Next(p.Count)];if(Math.Abs(a[0]-b[0])<30)continue;double m=(b[1]-a[1])/(b[0]-a[0]),n=a[1]-m*a[0];if(Math.Abs(m)>0.15)continue;int c=0;foreach(var q in p)if(Math.Abs(q[1]-m*q[0]-n)<2)c++;if(c>bc){bc=c;bm=m;bn=n;}}
  double su=0,sv=0,uu=0,uv=0;int z=0;foreach(var q in p)if(Math.Abs(q[1]-bm*q[0]-bn)<3){su+=q[0];sv+=q[1];uu+=q[0]*q[0];uv+=q[0]*q[1];z++;}double M=(z*uv-su*sv)/(z*uu-su*su);return new[]{M,(sv-M*su)/z,(double)z/p.Count};}
 public static double[] Esquinas(string f){int w,h,s;var a=Lee(f,out w,out h,out s);
  // caja: columnas y filas con mucha madera
  int[] cx=new int[w],cy=new int[h];for(int y=0;y<h;y++)for(int x=0;x<w;x++)if(Mad(a,y*s+x*3)){cx[x]++;cy[y]++;}
  int x0=w/2,x1=w/2,y0=h/2,y1=h/2;while(x0>1&&cx[x0-1]>h*0.22)x0--;while(x1<w-2&&cx[x1+1]>h*0.22)x1++;while(y0>1&&cy[y0-1]>w*0.25)y0--;while(y1<h-2&&cy[y1+1]>w*0.25)y1++;
  var L=new List<double[]>();var R=new List<double[]>();var T=new List<double[]>();var B=new List<double[]>();int k=8,mx=30;
  for(int y=y0+25;y<y1-25;y++){for(int x=Math.Max(0,x0-mx);x<x0+80;x++){int c=0;for(int j=0;j<k;j++)if(Mad(a,y*s+(x+j)*3))c++;if(c==k){L.Add(new double[]{y,x});break;}}
   for(int x=Math.Min(w-1,x1+mx);x>x1-80;x--){int c=0;for(int j=0;j<k;j++)if(Mad(a,y*s+(x-j)*3))c++;if(c==k){R.Add(new double[]{y,x});break;}}}
  for(int x=x0+25;x<x1-25;x++){for(int y=Math.Max(0,y0-mx);y<y0+80;y++){int c=0;for(int j=0;j<k;j++)if(Mad(a,(y+j)*s+x*3))c++;if(c==k){T.Add(new double[]{x,y});break;}}
   for(int y=Math.Min(h-1,y1+mx);y>y1-80;y--){int c=0;for(int j=0;j<k;j++)if(Mad(a,(y-j)*s+x*3))c++;if(c==k){B.Add(new double[]{x,y});break;}}}
  double[] l=Recta(L),r=Recta(R),t=Recta(T),b=Recta(B);var o=new List<double>();
  foreach(var q in new[]{new[]{l,t},new[]{r,t},new[]{r,b},new[]{l,b}}){double y=(q[1][0]*q[0][1]+q[1][1])/(1-q[1][0]*q[0][0]);double x=q[0][0]*y+q[0][1];o.Add(x/w);o.Add(y/h);}
  o.Add(l[2]);o.Add(r[2]);o.Add(t[2]);o.Add(b[2]);return o.ToArray();}
 static double[] H(double[] u,double[] v){var A=new double[8,9];for(int i=0;i<4;i++){double x=u[2*i],y=u[2*i+1],X=v[2*i],Y=v[2*i+1];double[] p={x,y,1,0,0,0,-X*x,-X*y,X},q={0,0,0,x,y,1,-Y*x,-Y*y,Y};for(int j=0;j<9;j++){A[2*i,j]=p[j];A[2*i+1,j]=q[j];}}
  for(int c=0;c<8;c++){int m=c;for(int r=c;r<8;r++)if(Math.Abs(A[r,c])>Math.Abs(A[m,c]))m=r;for(int j=0;j<9;j++){var t=A[c,j];A[c,j]=A[m,j];A[m,j]=t;}for(int r=0;r<8;r++)if(r!=c){double f=A[r,c]/A[c,c];for(int j=c;j<9;j++)A[r,j]-=f*A[c,j];}}var h=new double[8];for(int i=0;i<8;i++)h[i]=A[i,8]/A[i,i];return h;}
 // rect: donde cae la cubierta en la salida; giro=1 pone la izquierda arriba. meta: luz media de la madera
 public static double Hacer(string src,string dst,double[] e,int W,int Hh,double rx,double ry,double rw,double rh,int giro,double meta){int w,h,s;var a=Lee(src,out w,out h,out s);
  double[] P={rx,ry,rx+rw,ry,rx+rw,ry+rh,rx,ry+rh};double[] D=giro==0?P:new[]{P[2],P[3],P[4],P[5],P[6],P[7],P[0],P[1]};var E=new double[8];for(int i=0;i<4;i++){E[2*i]=e[2*i]*w;E[2*i+1]=e[2*i+1]*h;}var m=H(D,E);
  var L=new List<int>();var f=new float[W*Hh*3];for(int y=0;y<Hh;y++)for(int x=0;x<W;x++){double z=m[6]*x+m[7]*y+1,X=(m[0]*x+m[1]*y+m[2])/z,Y=(m[3]*x+m[4]*y+m[5])/z;X=Math.Max(0,Math.Min(w-2,X));Y=Math.Max(0,Math.Min(h-2,Y));int xi=(int)X,yi=(int)Y;double fx=X-xi,fy=Y-yi;int i=yi*s+xi*3,o=(y*W+x)*3;for(int c=0;c<3;c++)f[o+c]=(float)((a[i+c]*(1-fx)+a[i+3+c]*fx)*(1-fy)+(a[i+s+c]*(1-fx)+a[i+s+3+c]*fx)*fy);
    if((x+y)%7==0&&x>rx&&x<rx+rw&&y>ry&&y<ry+rh&&f[o+2]-f[o]>0.24*f[o+2])L.Add((int)f[o+2]);}
  L.Sort();double med=L[L.Count/2],g=Math.Log(meta/255)/Math.Log(med/255);if(g>1)g=1;
  using(var b=new Bitmap(W,Hh,PixelFormat.Format24bppRgb)){var d=b.LockBits(new Rectangle(0,0,W,Hh),ImageLockMode.WriteOnly,PixelFormat.Format24bppRgb);var q=new byte[d.Stride*Hh];for(int y=0;y<Hh;y++)for(int x=0;x<W;x++){int o=(y*W+x)*3;double mx=Math.Max(1,Math.Max(f[o],Math.Max(f[o+1],f[o+2])));double k=255*Math.Pow(mx/255,g)/mx;for(int c=0;c<3;c++)q[y*d.Stride+x*3+c]=(byte)Math.Min(255,f[o+c]*k);}Marshal.Copy(q,0,d.Scan0,q.Length);b.UnlockBits(d);
   var ci=ImageCodecInfo.GetImageEncoders();ImageCodecInfo j=null;foreach(var z in ci)if(z.MimeType=="image/jpeg")j=z;var ep=new EncoderParameters(1);ep.Param[0]=new EncoderParameter(System.Drawing.Imaging.Encoder.Quality,90L);b.Save(dst,j,ep);}return med;}
}
'@
Add-Type -ReferencedAssemblies System.Drawing -TypeDefinition @'
using System;using System.Drawing;using System.Drawing.Drawing2D;using System.Drawing.Imaging;using System.Runtime.InteropServices;using System.Threading.Tasks;
public static class Fondo{
 static double R(int x,int y,int k){unchecked{uint n=(uint)(x*374761393+y*668265263+k*1274126177);n=(n^(n>>13))*1274126177;return ((n^(n>>16))&0xffff)/65535.0;}}
 static double N(double x,double y,int k){int i=(int)Math.Floor(x),j=(int)Math.Floor(y);double a=x-i,b=y-j;a=a*a*(3-2*a);b=b*b*(3-2*b);return (R(i,j,k)*(1-a)+R(i+1,j,k)*a)*(1-b)+(R(i,j+1,k)*(1-a)+R(i+1,j+1,k)*a)*b-0.5;}
 // tipo 0 microcemento claro, 1 tejido, 2 verde de la marca
 public static void Hacer(string tabla,string dst,int W,int H,int rx,int ry,int rw,int rh,int tipo,double sx,double sy,int calidad){
  double[][] bs={new double[]{216,208,196},new double[]{203,190,169},new double[]{92,108,80}};var c0=bs[tipo];
  using(var b=new Bitmap(W,H,PixelFormat.Format24bppRgb)){var d=b.LockBits(new Rectangle(0,0,W,H),ImageLockMode.WriteOnly,PixelFormat.Format24bppRgb);int S=d.Stride;var q=new byte[S*H];double e=rw/860.0;
   Parallel.For(0,H,y=>{for(int x=0;x<W;x++){double v;double X=x/e,Y=y/e;
     if(tipo==1){double u=X+N(X/60,Y/60,5)*5,w=Y+N(X/60,Y/60,6)*5;int i=(int)Math.Floor(u/7),j=(int)Math.Floor(w/7);double fu=u/7-i,fw=w/7-j;bool arr=((i+j)&1)==0;double hilo=arr?Math.Sin(fu*Math.PI):Math.Sin(fw*Math.PI);v=-13+17*Math.Sqrt(Math.Max(0,hilo))+(arr?R(i,j/9,1):R(i/9,j,2))*13-6+N(X/170,Y/170,3)*9+(R(x,y,9)-.5)*8;}
     else v=N(X/330,Y/330,1)*20+N(X/120+N(X/90,Y/90,8)*1.6,Y/70,2)*11+N(X/38,Y/20,3)*5+N(X/7,Y/7,4)*3+(R(x,y,9)-.5)*4;
     // luz suave que entra de un lado
     double lz=1.05-0.13*((sx>0?X:W/e-X)/(W/e))-0.05*(Y/(H/e));
     // sombra de la cubierta: contacto y caida
     double ax=Math.Max(Math.Max(rx-x,x-rx-rw),0),ay=Math.Max(Math.Max(ry-y,y-ry-rh),0),d1=Math.Sqrt(ax*ax+ay*ay)/e;
     double px=x-sx*e,py=y-sy*e;double m=26*e;double bx=Math.Max(Math.Max(rx+m-px,px-rx-rw+m),0),by=Math.Max(Math.Max(ry+m-py,py-ry-rh+m),0),d2=Math.Sqrt(bx*bx+by*by)/e;
     double som=(1-0.24*Math.Exp(-d1/7))*(1-0.33*Math.Exp(-(d2*d2)/(2*38*38)));
     int o=y*S+x*3;for(int c=0;c<3;c++)q[o+2-c]=(byte)Math.Max(0,Math.Min(255,(c0[c]+v)*lz*(0.06*(c==2?1:0)*(1-som)+som)));}});
   Marshal.Copy(q,0,d.Scan0,q.Length);b.UnlockBits(d);
   using(var t=new Bitmap(tabla))using(var g=Graphics.FromImage(b))using(var ch=new Bitmap(rw,rh,PixelFormat.Format24bppRgb)){using(var g2=Graphics.FromImage(ch)){g2.InterpolationMode=InterpolationMode.HighQualityBicubic;g2.PixelOffsetMode=PixelOffsetMode.HighQuality;g2.DrawImage(t,new Rectangle(0,0,rw,rh));}
    g.SmoothingMode=SmoothingMode.AntiAlias;float r=(float)(9*e);using(var p=new GraphicsPath())using(var br=new TextureBrush(ch)){br.TranslateTransform(rx,ry);p.AddArc(rx,ry,r,r,180,90);p.AddArc(rx+rw-r,ry,r,r,270,90);p.AddArc(rx+rw-r,ry+rh-r,r,r,0,90);p.AddArc(rx,ry+rh-r,r,r,90,90);p.CloseFigure();g.FillPath(br,p);}}
   ImageCodecInfo jp=null;foreach(var zz in ImageCodecInfo.GetImageEncoders())if(zz.MimeType=="image/jpeg")jp=zz;var ep=new EncoderParameters(1);ep.Param[0]=new EncoderParameter(System.Drawing.Imaging.Encoder.Quality,(long)calidad);b.Save(dst,jp,ep);}}
}
'@
$c='G:\Mi unidad\Casa Zaru\Biblioteca\Camara Nikon 2026-12-23\2025-08-04 Escritorio desde arriba\_DSC'
$g="$env:LOCALAPPDATA\CasaZaru\fototeca\camara-nikon\g\108D3500__DSC"; $tm=Join-Path $env:TEMP 'cz-tablas'
[void][IO.Directory]::CreateDirectory($tm);[void][IO.Directory]::CreateDirectory($Out)
$sombra=@{'0283'=20;'0285'=20;'0295'=20;'0310'=-20;'0313'=-20}
foreach($n in $Lista.Split(',')){
 if(-not(Test-Path "$tm\$n.jpg")){$e=[Mesa]::Esquinas("$g$n.jpg");[void][Mesa]::Hacer("$c$n.JPG","$tm\$n.jpg",$e,1200,2208,-7,-7,1214,2222,1,180)}
 $s=$sombra[$n]
 [Fondo]::Hacer("$tm\$n.jpg","$Out\$n-reel.jpg",1080,1920,120,186,840,1548,0,$s,24,92)
 foreach($k in 0,1,2){[Fondo]::Hacer("$tm\$n.jpg","$Out\$n-$k.jpg",1080,1350,215,77,650,1196,$k,$s,24,92)}}
