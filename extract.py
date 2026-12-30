import osmium,json,sys,collections
src=sys.argv[1]
stamp=osmium.io.Reader(src).header().get('osmosis_replication_timestamp')
centers=[(21.47,-157.98),(20.8,-156.33),(19.62,-155.51),(22.06,-159.53),(21.14,-157.04),(20.83,-156.93)]
packs=[dict(date=stamp,roads=[],spots=[]) for _ in centers]
def pack(x,y):
 if not 18.8<y<22.4 or not -160.3<x<-154.7:return
 return packs[min(range(6),key=lambda i:(centers[i][0]-y)**2+(centers[i][1]-x)**2)]
class Extract(osmium.SimpleHandler):
 def spot(self,o,x,y):
  p=pack(x,y)
  if not p:return
  g=o.tags.get
  if g('internet_access:fee')=='yes' or not g('name'):return
  kind=g('amenity') or g('tourism') or g('shop') or g('leisure') or g('aeroway')
  cat=dict(cafe='カフェ',library='図書館',mall='モール',aerodrome='空港',terminal='空港',hotel='ホテル',hostel='ホテル',park='公園',community_centre='公共施設',townhall='公共施設',restaurant='飲食店',fast_food='飲食店').get(kind,'その他')
  fee=g('internet_access:fee')
  rule='時間制限あり' if g('internet_access:duration') else '宿泊者・利用者限定' if fee=='customers' or g('access')=='customers' else '購入が必要' if g('internet_access')=='customers' and g('fee')=='yes' else '完全無料' if fee=='no' and g('access')=='yes' and cat in ('図書館','公共施設','公園','空港') else '要確認'
  p['spots'].append(dict(id=o.type_str()+'/'+str(o.id),name=g('name'),cat=cat,x=x,y=y,address=' '.join(filter(None,[g('addr:'+k) for k in ['housenumber','street','city']])),ssid=g('internet_access:ssid',''),hours=g('opening_hours',''),check=g('check_date:internet_access',''),rule=rule,note=' / '.join(filter(None,['OSMで無料・一般利用可' if rule=='完全無料' else '通信無料・施設条件は要確認' if fee=='no' else None,g('internet_access:description'),g('internet_access:duration')]))))
 def node(self,o):
  if o.tags.get('internet_access')=='wlan':self.spot(o,o.location.lon,o.location.lat)
 def way(self,o):
  g=o.tags.get
  h=g('highway')
  coast=g('natural')=='coastline'
  wifi=g('internet_access')=='wlan'
  if not (h or coast or wifi):return
  a=[(n.lon,n.lat) for n in o.nodes if n.location.valid()]
  if len(a)<2:return
  x,y=a[len(a)//2]
  if wifi:self.spot(o,x,y)
  p=pack(x,y)
  if not p or not (h or coast):return
  if h in ('construction','proposed','raceway','platform'):return
  mask=0
  if h and g('access') not in ('private','no'):
   for bit,key,ok in [(1,'foot',not h.startswith('motorway')),(2,'motor_vehicle',h not in 'path pedestrian steps cycleway footway bridleway corridor track'.split()),(4,'bicycle',not h.startswith('motorway') and h not in 'steps footway corridor bridleway'.split())]:
    if g(key) in ('yes','designated','permissive') or (ok and g(key) not in ('private','no','dismount') and (bit==1 or g('vehicle')!='no')):mask|=bit
  one=g('oneway','yes' if g('junction')=='roundabout' or h=='motorway' else '')
  if one=='-1':a.reverse()
  back=mask & (5 if g('oneway:bicycle')=='no' else 1) if one in ('yes','1','true','-1') else mask
  p['roads'].append(dict(name=g('name',''),f=mask,b=back,k=0 if coast else 1 if h in ('motorway','trunk','primary','secondary') else 2 if mask&2 else 3,a=[round(v*1e6) for pt in a for v in pt]))
Extract().apply_file(src,locations=True,idx='flex_mem')
for i,p in enumerate(packs):
 print(i,len(p['roads']),len(p['spots']),collections.Counter(s['rule'] for s in p['spots']))
 json.dump(p,open('App/Data/%s.json'%i,'w'),separators=(',',':'))
