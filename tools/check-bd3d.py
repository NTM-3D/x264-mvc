#!/usr/bin/env python3
"""Check a Blu-ray 3D ISO (or a raw .mvc stream) made by encode-mvc.ps1.

ISO: read rate of both views together, late pictures, clock reference gaps.
Both: same valid timing and buffer data in the headers of both views.
MVC: NAL order and four slices per view in every access unit.
Exit code 1 if a limit is broken. Usage: check-bd3d.py file.iso [file.mvc ...]"""
import sys,collections,re
SEC=2048;AU=6144
def scan(path):
    d=open(path,'rb').read()
    pk=[];i=0;n=len(d)
    while i+AU<=n:
        if all(d[i+4+192*k]==0x47 for k in range(32)):
            for k in range(32):
                p=d[i+192*k:i+192*k+192]
                ats=int.from_bytes(p[:4],'big')&0x3fffffff
                pk.append((ats,((p[5]&31)<<8)|p[6],p))
            i+=AU
        else: i+=SEC
    return pk
def ts(b): return ((b[0]>>1&7)<<30)|(b[1]<<22)|((b[2]>>1)<<15)|(b[3]<<7)|(b[4]>>1)

class Bits:
    def __init__(s,b):
        b=re.sub(b'\0\0\3',b'\0\0',b); s.v=int.from_bytes(b,'big'); s.n=len(b)*8; s.p=0
    def u(s,n): s.p+=n; return s.v>>(s.n-s.p)&((1<<n)-1)
    def ue(s):
        z=0
        while not s.u(1): z+=1
        return (1<<z)-1+s.u(z)

def hrd(r):
    n=r.ue()+1; a=r.u(4); b=r.u(4)
    c=[((r.ue()+1)<<(6+a),(r.ue()+1)<<(4+b),r.u(1)) for _ in range(n)]
    return {'rate':c[0][0],'buffer':c[0][1],'lengths':(r.u(5)+1,r.u(5)+1,r.u(5)+1,r.u(5))}

def sps(nal):
    """Fields of an SPS or subset SPS that a hardware decoder needs."""
    r=Bits(nal[1:]); o={'profile':r.u(8)}; r.u(8); o['level']=r.u(8)
    r.ue();r.ue();r.ue();r.ue();r.u(1)
    if r.u(1): raise ValueError('scaling lists')
    r.ue()
    if r.ue()==0: r.ue()
    r.ue();r.u(1); o['size']=(r.ue()+1,r.ue()+1)
    if not r.u(1): r.u(1)
    r.u(1)
    if r.u(1): r.ue();r.ue();r.ue();r.ue()
    if not r.u(1): return o
    if r.u(1) and r.u(8)==255: r.u(32)
    if r.u(1): r.u(1)
    if r.u(1):
        r.u(4)
        if r.u(1): r.u(24)
    if r.u(1): r.ue();r.ue()
    if r.u(1): o['timing']=(r.u(32),r.u(32)); r.u(1)
    if r.u(1): o['hrd']=hrd(r)
    return o

def check_headers(base,dep):
    """Both views must describe the same timing; a zero or missing one gives a black picture on hardware."""
    bad=[]
    def find(d,t): m=re.search(b'\0\0\1[%c%c%c]'%(t|0x20,t|0x40,t|0x60),d,re.S); return sps(d[m.end()-1:m.end()+400]) if m else None
    b,s=find(base,7),find(dep,15)
    if not b or not s: return ['a view has no sequence header']
    for n,x in(('first',b),('second',s)):
        print('  %s view header: profile %d, level %d, timing %s, buffer %s'%(n,x['profile'],x['level'],x.get('timing'),x.get('hrd')))
        t=x.get('timing')
        if not t or not t[0] or not t[1]: bad.append('%s view has no valid timing in its header'%n)
        if 'hrd' not in x: bad.append('%s view has no buffer data in its header'%n)
    if b.get('timing')!=s.get('timing'): bad.append('the views have different timing')
    if 'hrd' in b and 'hrd' in s and b['hrd']['lengths']!=s['hrd']['lengths']: bad.append('the views have different buffer field lengths')
    if b['size']!=s['size']: bad.append('the views have different sizes')
    return bad

def first_data(packets,pid,limit=400000):
    out=bytearray()
    for _,p,b in packets:
        if p==pid and b[7]&0x10:
            q=b[4:]; q=q[4+(q[4]+1 if q[3]&0x20 else 0):]
            if b[5]&0x40: q=q[9+q[8]:]
            out+=q
            if len(out)>limit: break
    return bytes(out)

def check_iso(path):
    pk=scan(path); bad=[]
    clips={0:[],1:[]}; cur=0
    for u in range(0,len(pk),32):
        g=pk[u:u+32]; pids={p for _,p,_ in g}
        cur=0 if 0x1011 in pids or any(0x1100<=p<0x1fff for p in pids) else 1 if 0x1012 in pids else cur
        clips[cur]+=g
    if not clips[0] or not clips[1]: return ['no 3D stream pair found']
    bad+=check_headers(first_data(clips[0],0x1011),first_data(clips[1],0x1012))
    times={}
    for k,l in clips.items():
        off=0;prev=None;times[k]=[]
        for a,p,b in l:
            if prev is not None and a<prev-(1<<29): off+=1<<30
            prev=a; times[k].append(((a+off)/27e6,p,b))
    allp=sorted(t for k in times for t,_,_ in times[k])
    def peak(l,win):
        best=j=0
        for i,t in enumerate(l):
            while t-l[j]>=win: j+=1
            best=max(best,(i-j+1)*188*8/1e6/win)
        return best
    for win in(1,.25):
        r=peak(allp,win); print('  both views, peak over %g s: %.1f Mb/s'%(win,r))
        if r>48.05: bad.append('read rate above 48 Mb/s over %g s'%win)
    r=peak([t for t,_,_ in times[1]],.25)
    if r>35.05: bad.append('second view above 35 Mb/s')
    for k,pid in((0,0x1011),(1,0x1012)):
        pcrs=[];aus=[];size=[]
        for t,p,b in times[k]:
            b=b[4:]
            if b[3]&0x20 and b[4]>0 and b[5]&0x10:
                pcrs.append((t,((b[6]<<25)|(b[7]<<17)|(b[8]<<9)|(b[9]<<1)|(b[10]>>7))/90000))
            if p!=pid: continue
            if b[1]&0x40:
                q=b[4+(b[4]+1 if b[3]&0x20 else 0):]
                if q[:3]==b'\0\0\1' and q[7]>>6: aus.append([ts(q[14:19] if q[7]>>6==3 else q[9:14])/90000,t]); size.append([])
            if aus: aus[-1][1]=t; size[-1].append(t)
        if not pcrs or not aus: bad.append('view %d has no clock or pictures'%k); continue
        ofs=pcrs[0][1]-pcrs[0][0]; late=sum(t+ofs>d for d,t in aus)
        gap=max((b[0]-a[0] for a,b in zip(pcrs,pcrs[1:])),default=0)*1000
        fill=top=0; gone=0; out=[(d-ofs,len(s)) for (d,_),s in zip(aus,size)]
        for s in size:
            for t in s:
                while gone<len(out) and out[gone][0]<=t: fill-=out[gone][1]; gone+=1
                fill+=1; top=max(top,fill)
        top*=184*8/1e6
        print('  view %d: %d pictures, %d late, clock gap %.0f ms, player buffer %.1f Mbit'%(k,len(aus),late,gap,top))
        if top>30: bad.append('view %d needs more than the 30 Mbit player buffer'%k)
        if late: bad.append('view %d has late pictures'%k)
        if gap>100: bad.append('view %d clock gap above 100 ms'%k)
    return bad

def check_mvc(path):
    d=open(path,'rb').read(); aus=[]
    for m in re.finditer(b'\0\0\1',d):
        if m.end()>=len(d): break
        t=d[m.end()]&31
        if t==9 or not aus: aus.append([])
        aus[-1].append(t)
    bad=set()
    for a in aus:
        if a[0]!=9: bad.add('access unit does not start with a delimiter')
        if sum(t in(1,5) for t in a)!=4 or a.count(20)!=4: bad.add('not four slices per view')
        if 5 in a and [t for t in a if t in(7,8,15)]!=[7,8,15,8]: bad.add('parameter sets missing or out of order at IDR')
    print('  %d access units'%len(aus))
    return check_headers(d,d)+sorted(bad)

if __name__=='__main__':
    fail=False
    for path in sys.argv[1:]:
        print(path); bad=(check_iso if path.lower().endswith('.iso') else check_mvc)(path)
        print('  FAIL: '+'; '.join(bad) if bad else '  OK'); fail|=bool(bad)
    sys.exit(fail)
