# Ilustracje kategorii (płaskie, konturowe) dla produktów bez modelu 3D.
import os; os.chdir(os.path.join(os.path.dirname(os.path.abspath(__file__)),'..','assets','thumbs'))
def P(pts,fill,s='#0e2419'): return f'<path d="M{pts}Z" fill="{fill}" stroke="{s}" stroke-width=".8" stroke-linejoin="round"/>'
IV,SH,DK,KR,KD,CB,AC='#ece8d8','#c9c5b2','#a9a591','#c99b66','#9c7345','#3a3f3d','#86c79c'
def box(x,y,w,h,d,f=IV,s=SH,t='#f8f5e8'):
    return (P(f'{x} {y}h{w}v{h}h{-w}',f)+P(f'{x} {y}l{d} {-d*.6}h{w}l{-d} {d*.6}',t)+P(f'{x+w} {y}l{d} {-d*.6}v{h}l{-d} {d*.6}',s))
def roll(x,y,L,r,tip=None):
    o=f'<path d="M{x} {y-r}h{L}a{r*.5} {r} 0 0 1 0 {2*r}h{-L}Z" fill="{IV}" stroke="#0e2419" stroke-width=".8"/>'
    if tip: o+=f'<path d="M{x+L*.7} {y-r}h{L*.3}a{r*.5} {r} 0 0 1 0 {2*r}h{-L*.3}a{r*.5} {r} 0 0 0 0 {-2*r}Z" fill="{tip}" stroke="#0e2419" stroke-width=".8"/>'
    return o+f'<ellipse cx="{x}" cy="{y}" rx="{r*.5}" ry="{r}" fill="#f8f5e8" stroke="#0e2419" stroke-width=".8"/><ellipse cx="{x}" cy="{y}" rx="{r*.18}" ry="{r*.4}" fill="{DK}"/>'
def display(items,header=IV):
    return (P('10 8h24l5 -3v16l-5 3h-24',header)+f'<path d="M15 15h14" stroke="{AC}" stroke-width="2"/>'+items+P('7 25h29v11h-29',IV)+P('36 25l6 -4v11l-6 4',SH)+f'<path d="M12 31h19" stroke="{AC}" stroke-width="2"/>')
D={
 'display':display(''.join(box(x,21,6,5,3,CB,'#262a28','#555b58') for x in (10,18,26))),
 'roll':box(5,20,24,13,6)+roll(20,33,17,5)+f'<path d="M9 26h15" stroke="{AC}" stroke-width="2"/>',
 'roll-filter':box(5,20,24,13,6)+roll(20,33,17,5,KR)+f'<path d="M9 26h15" stroke="{AC}" stroke-width="2"/>',
 'display-roll':display(''.join(roll(x,21,4,4) for x in (11,19,27,35))),
 'tray':P('4 17l9 -8h28l-6 8','#dfe6da')+P('4 17h31l-3 14h-25',CB)+P('35 17l6 -8l-4 14l-5 8','#262a28')+P('9 20h21l-2 7h-17','#54605a'),
 'carbon-paper':box(6,18,26,9,7)+f'<path d="M10 22h17" stroke="{AC}" stroke-width="2"/>'+roll(13,33,20,3.2,CB),
 'carbon-roll':roll(9,17,23,7)+roll(13,32,21,4,CB),
 'display-carbon':display(''.join(roll(x,21,4,3.4,CB) for x in (11,19,27,35)),'#dfe6da'),
 'carbon-pack':box(9,14,22,22,7)+''.join(f'<circle cx="{14+i*6}" cy="{y}" r="2.4" fill="{CB}"/>' for y in (21,28) for i in range(3)),
}
for n,b in D.items():
    open(f'{n}.svg','w').write(f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 46 42">{b}</svg>\n')
