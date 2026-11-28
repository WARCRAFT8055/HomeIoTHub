import json, time, urllib.request
B='http://192.168.1.4/json'
def get(p): return json.load(urllib.request.urlopen(B+p, timeout=6))
def post(d):
    r=urllib.request.Request(B+'/state', json.dumps(d).encode(), {'Content-Type':'application/json'}); return urllib.request.urlopen(r, timeout=6).read()
eff=get('/eff'); pal=get('/pal'); st=get('')['state']; s0=st['seg'][0]
orig={"on":st['on'],"bri":st['bri'],"seg":[{"id":0,"fx":s0['fx'],"sx":s0['sx'],"ix":s0['ix'],"pal":s0['pal'],"col":s0['col']}]}
print("original:", orig, "| fx name:", eff[s0['fx']], "| pal:", pal[s0['pal']])
def idx(lst,name): return lst.index(name) if name in lst else None
themes=[("Aurora borealis","Aurora","Aurora",110),("Ember fireplace","Fire 2012","Fire",100),("Deep ocean","Colorwaves","Ocean",100),("Cinema glow","Breathe","Sunset",90)]
for title,e,p,bri in themes:
    fx,pa=idx(eff,e),idx(pal,p)
    print("THEME:",title,"| effect",e,fx,"| palette",p,pa, flush=True)
    if fx is None or pa is None: print("  (name not found, skipped)"); continue
    post({"on":True,"bri":bri,"seg":[{"id":0,"fx":fx,"sx":120,"ix":160,"pal":pa}]}); time.sleep(8)
print("restoring..."); post(orig); time.sleep(1)
s=get('')['state']; print("now: bri",s['bri'],"fx",s['seg'][0]['fx'],"pal",s['seg'][0]['pal'],"col",s['seg'][0]['col'])
