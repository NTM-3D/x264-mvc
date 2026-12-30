#!/usr/bin/env python3
"""Check a Blu-ray 3D ISO (or a raw .mvc stream) made by encode-mvc.ps1.

ISO: read rate of both views together, late pictures, clock reference gaps.
Both: the rules for the video streams in the BDA white paper 2.B, July 2011
(chapter 6 and Annex A): picture format, headers, slices, GOPs, prohibited units.
With --max the read rate may be 64 Mb/s for both views and 48 for each, the most the
format allows, instead of 48 Mb/s for both.
Exit code 1 if a limit is broken. Usage: check-bd3d.py [--max] file.iso [file.mvc ...]"""
import sys,collections,re
SEC=2048;AU=6144;TOTAL=48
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
    """Fields of an SPS or subset SPS that the format limits."""
    r=Bits(nal[1:]); o={'profile':r.u(8)}; r.u(8); o['level']=r.u(8)
    r.ue();r.ue();r.ue();r.ue();r.u(1)
    if r.u(1): raise ValueError('scaling lists')
    r.ue()
    if r.ue()==0: r.ue()
    o['refs']=r.ue();r.u(1); o['size']=(r.ue()+1,r.ue()+1)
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
    low=0
    if r.u(1): o['hrd']=hrd(r); low=1
    if r.u(1): hrd(r); low=1
    if low: r.u(1)
    r.u(1); o['dpb']=o['refs']
    if r.u(1): r.u(1);r.ue();r.ue();r.ue();r.ue();r.ue(); o['dpb']=r.ue()
    return o

def check_headers(base,dep):
    """Both views must describe the same timing; A.3.1."""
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
    if b['level']!=s['level']: bad.append('the views have different levels')
    if b['dpb']+s['dpb']>6 or s['dpb']>4: bad.append('more than 6 frames (4 in the second view) in the picture buffer')
    t=b.get('timing') or (1,1); fps=t[1]/t[0]/2 if t[0] else 0
    if not any(b['size'][0]==w and abs(fps-f)<.0005 for w,f in((120,24000/1001),(80,60000/1001),(80,50))):
        bad.append('%d wide at %.3f fps is not a Blu-ray 3D picture format'%(b['size'][0]*16,fps))
    return bad

def units(d):
    """NAL units as (type, nal_ref_idc, offset of the header byte, end)."""
    l=[m.end() for m in re.finditer(b'\0\0\1',d)]
    return [(d[a]&31,d[a]>>5&3,a,b) for a,b in zip(l,l[1:]+[len(d)+3]) if a<len(d)]

def pictures(d,l,start):
    """Group units into pictures; each starts with a delimiter of type start."""
    out=[]
    for u in l:
        if u[0]==start or not out: out.append([])
        out[-1].append(u)
    return out

def slice_type(d,u):
    r=Bits(d[u[2]+(4 if u[0]==20 else 1):][:24]); r.ue(); return r.ue()%5

def check_structure(bd,base,dd,dep,fps,muxed):
    """base and dep: units of each picture of the views, in the data bd and dd (Annex A.2 to A.4)."""
    bad=set(); gop=0; named=None; longest=0
    if len(base)!=len(dep): bad.add('the views have %d and %d pictures'%(len(base),len(dep)))
    for b,s in zip(base,dep):
        bt=[u[0] for u in b]; st=[u[0] for u in s]
        if bt[0]!=9: bad.add('a picture does not start with a delimiter')
        if muxed and st[0]!=24: bad.add('a picture of the second view does not start with its delimiter')
        if {14,15,20}&set(bt): bad.add('prefix, subset header or extension units in the base view')
        bs=[u for u in b if u[0] in(1,5)]; ss=[u for u in s if u[0]==20]
        if len(bs)<6 or len(ss)<6: bad.add('fewer than six slices in a view')
        if not bs or not ss: continue
        if {u[1] for u in bs}!={u[1] for u in ss}: bad.add('nal_ref_idc differs between the views')
        if (slice_type(bd,bs[0])==1)!=(slice_type(dd,ss[0])==1): bad.add('B pictures differ between the views')
        nested=set(); offsets=None; timing={}; want={}
        for u in b:
            if u[0]!=6: continue
            n=re.sub(b'\0\0\3',b'\0\0',bd[u[2]:u[3]])
            if n[1]==0: want[0]=int.from_bytes(n[3:3+n[2]],'big')<<8 # the header number differs in length
            if n[1]==1: want[1]=n[3:3+n[2]]
        for u in s:
            if u[0]!=6: continue
            n=re.sub(b'\0\0\3',b'\0\0',dd[u[2]:u[3]])
            if n[1]!=37: bad.add('a message of the second view is not nested'); continue
            q=Bits(n[3:]+bytes(8))
            if q.u(1):
                for _ in range(q.ue()+1): q.u(10)
                q.u(3)
            elif not q.u(1):
                for _ in range(q.ue()+1): q.u(10)
            c=n[3+(q.p+7)//8:]; nested.add(c[0])
            if c[0]<2: timing[c[0]]=c[2:2+c[1]]
            if c[0]==0: timing[0]=int.from_bytes(timing[0],'big')&((1<<(8*c[1]-3))-1)
            k=n.find(b'OFMD')
            if k>0: offsets=(n[k+4]&15,n[k+11],muxed and ts(n[k+5:k+10]))
        if want.get(1)!=timing.get(1): bad.add('picture timing differs between the views')
        if (0 in want)!=(0 in timing): bad.add('buffering period in one view only')
        elif 0 in want:
            x,y=(re.sub('10*$','',bin(v)[2:]) for v in(want[0]>>8,timing[0]))
            if x[1:].lstrip('0')!=y.lstrip('0'): bad.add('buffering period differs between the views')
        if (7 in bt)!=(15 in st): bad.add('headers are not in the same pictures of both views')
        if 7 in bt:
            if named is not None and named!=gop: bad.add('offset metadata names %d frames, the GOP has %d'%(named,gop))
            longest=max(longest,gop); gop=0; named=offsets and offsets[1]
            if bt.count(7)!=1 or st.count(15)!=1: bad.add('more than one sequence header in a GOP')
            if offsets is None: bad.add('no offset metadata at the start of a GOP')
            elif offsets[0]!={24:1,60:7,50:6}.get(round(fps)): bad.add('offset metadata has the wrong frame rate')
        gop+=1
    longest=max(longest,gop)
    if named is not None and named!=gop: bad.add('offset metadata names %d frames, the last GOP has %d'%(named,gop))
    if longest>round(fps): bad.add('a GOP of %d frames'%longest)
    print('  structure: %d pictures per view, longest GOP %d'%(len(base),longest))
    return sorted(bad)

def stream(packets,pid):
    """Elementary stream of a PID, and whether only the packets with offset metadata have priority (A.6)."""
    out=bytearray(); prio=[]
    for _,p,b in packets:
        if p!=pid or not b[7]&0x10: continue
        q=b[4:]; high=q[1]>>5&1; q=q[4+(q[4]+1 if q[3]&0x20 else 0):]
        if b[5]&0x40: q=q[9+q[8]:]
        if q: prio.append((len(out),len(out)+len(q),high)); out+=q
    d=bytes(out); ok=True; want=[]
    if pid==0x1012:
        l=units(d); want=[(u[2]-3,u[3]) for u in l if u[0]==6 and b'OFMD' in d[u[2]:u[3]]]
    high=[(a,b) for a,b,h in prio if h]
    k=0
    for a,b in high:
        while k<len(want) and want[k][1]-3<=a: k+=1
        if k>=len(want) or a<want[k][0]-1 or b>want[k][1]-3+1: ok=False
    if sum(b-a for a,b in high)<sum(b-3-a for a,b in want): ok=False
    return d,ok

def rate(d):
    m=re.search(b'\0\0\1[\x27\x47\x67]',d); t=sps(d[m.end()-1:m.end()+400]).get('timing') if m else None
    return t[1]/t[0]/2 if t and t[0] else 0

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
    es=[]
    for k,pid,start in((0,0x1011,9),(1,0x1012,24)):
        d,ok=stream(clips[k],pid); es+=[d,pictures(d,units(d),start)]
        if not ok: bad.append('transport priority of view %d does not match its offset metadata'%k)
    bad+=check_structure(*es,rate(es[0]),True)
    # A TrueHD track has to carry an AC-3 version of itself, marked 0x76 in its packet headers.
    lossless=set(); core=set()
    for _,p,b in clips[0]:
        b=b[4:]
        if not b[1]&0x40: continue
        q=b[4+(b[4]+1 if b[3]&0x20 else 0):]
        if p==0x100:
            i=13+((q[11]&15)<<8|q[12]); end=4+((q[2]&15)<<8|q[3])-4
            while i+5<=min(end,len(q)):
                if q[i]==0x83: lossless.add((q[i+1]&31)<<8|q[i+2])
                i+=5+((q[i+3]&15)<<8|q[i+4])
        elif p in lossless and q[:3]==b'\0\0\1' and q[8]>=3 and q[8+q[8]]==0x76: core.add(p)
    for p in sorted(lossless-core): bad.append('sound track %d is TrueHD without its AC-3 part, players may stay silent'%(p-0x1100+1))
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
        if r>TOTAL+.05: bad.append('read rate above %d Mb/s over %g s'%(TOTAL,win))
        for k in times:
            r=peak([t for t,_,_ in times[k]],win)
            if r>48.05: bad.append('view %d read at %.1f Mb/s, above 48'%(k,r))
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
    d=open(path,'rb').read(); base=[]; dep=[]; bad=set()
    for a in pictures(d,units(d),9):
        t=[u[0] for u in a]; b=[];s=[]; second=False
        for u in a:
            if u[0]==15: second=True
            nested=u[0]==6 and d[u[2]+1]==37
            (s if u[0]==20 or u[0]==15 or nested or (second and u[0]==8) else b).append(u)
        base.append(b); dep.append(s)
        if 5 in t and [x for x in t if x in(7,8,15)]!=[7,8,15,8]: bad.add('parameter sets missing or out of order at IDR')
    return check_headers(d,d)+check_structure(d,base,d,dep,rate(d),False)+sorted(bad)

if __name__=='__main__':
    fail=False
    if '--max' in sys.argv: TOTAL=64
    for path in [a for a in sys.argv[1:] if a!='--max']:
        print(path); bad=(check_iso if path.lower().endswith('.iso') else check_mvc)(path)
        print('  FAIL: '+'; '.join(bad) if bad else '  OK'); fail|=bool(bad)
    sys.exit(fail)
