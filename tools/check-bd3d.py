#!/usr/bin/env python3
"""Check a Blu-ray 3D ISO (or a raw .mvc stream) made by encode-mvc.ps1.

ISO: read rate of both views together, late pictures, clock reference gaps.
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

def check_iso(path):
    pk=scan(path); bad=[]
    clips={0:[],1:[]}; cur=0
    for u in range(0,len(pk),32):
        g=pk[u:u+32]; pids={p for _,p,_ in g}
        cur=0 if 0x1011 in pids or any(0x1100<=p<0x1fff for p in pids) else 1 if 0x1012 in pids else cur
        clips[cur]+=g
    if not clips[0] or not clips[1]: return ['no 3D stream pair found']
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
    return sorted(bad)

if __name__=='__main__':
    fail=False
    for path in sys.argv[1:]:
        print(path); bad=(check_iso if path.lower().endswith('.iso') else check_mvc)(path)
        print('  FAIL: '+'; '.join(bad) if bad else '  OK'); fail|=bool(bad)
    sys.exit(fail)
