namespace Camero;
sealed record CameraModes(int Bits){
    public static readonly string[] Lenses=["back","wide","front"];
    public static readonly int[] Heights=[720,1080,2160], Rates=[30,60];
    public bool Supports(string lens,int height=0,int fps=0){
        int l=Array.IndexOf(Lenses,lens);
        if(Bits<=0||l<0)return false;
        int group=(Bits>>(6*l))&63;
        if(height==0)return group!=0;
        int h=Array.IndexOf(Heights,height);
        if(h<0)return false;
        return ((group>>(2*h))&(fps switch{0=>3,30=>1,60=>2,_=>0}))!=0;
    }
    public bool Fit(Settings s){
        if(Bits<=0||Supports(s.lens,s.height,s.fps))return false;
        if(!Supports(s.lens))s.lens=Lenses.First(l=>Supports(l));
        if(!Supports(s.lens,s.height))s.height=new[]{1080,720,2160}.First(h=>Supports(s.lens,h));
        if(!Supports(s.lens,s.height,s.fps))s.fps=Supports(s.lens,s.height,30)?30:60;
        return true;
    }
}
