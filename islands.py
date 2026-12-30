import json,shapely as s
files=['App/Data/%s.json'%i for i in range(6)]
packs=[json.load(open(f)) for f in files]
coast=[s.LineString(list(zip(r['a'][::2],r['a'][1::2]))) for p in packs for r in p['roads'] if not r['k']]
polys=sorted(s.polygonize(coast).geoms,key=lambda p:-p.area)
out=[dict(date=p['date'],spots=[],roads=[]) for p in packs]
for i,j in enumerate([2,1,0,3,4,5,3,1]):
 poly=polys[i]
 out[j]['roads'].append(dict(name='',f=0,b=0,k=0,a=[int(v) for pt in poly.simplify(40).exterior.coords for v in pt]))
for i,p in enumerate(packs):
 for key in ['roads','spots']:
  for r in p[key]:
   if key=='roads':
    if not r['k']:continue
    x,y=r['a'][:2]
   else:x,y=r['x']*1e6,r['y']*1e6
   if i in (1,4,5):
    i2=4 if y>21040000 else 5 if x< -156760000 else 1
   else:i2=i
   out[i2][key].append(r)
for f,p in zip(files,out):
 print(len(p['spots']))
 json.dump(p,open(f,'w'),separators=(',',':'))
