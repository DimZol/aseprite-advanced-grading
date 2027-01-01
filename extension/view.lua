local I=require("i18n")
local tr=I.text
local V={}
local floor,min,max=math.floor,math.min,math.max
local function col(r,g,b) return Color{r=r,g=g,b=b} end
local bg,low,high,accent,fg,dim=col(29,31,37),col(46,49,58),col(55,58,68),col(108,217,198),col(235,238,245),col(157,165,184)
local selected=col(42,72,76)
local function box(gc,c,x,y,w,h)
  if w>0 and h>0 then gc.color=c;gc:fillRect(Rectangle(x,y,w,h)) end
end
local function label(gc,c,str,x,y)
  gc.color=c;gc:fillText(str,x,y)
end
function V.histogram(img)
  local bins={}
  for i=1,96 do bins[i]=0 end
  local raw=img.bytes
  local step=4*max(1,floor(img.width*img.height/65536))
  local peak=1
  for i=1,#raw,step do
    local r,g,b,a=raw:byte(i,i+3)
    if a>0 then
      local idx=1+floor((r*.2126+g*.7152+b*.0722)*96/256)
      bins[idx]=bins[idx]+1
      peak=max(peak,bins[idx])
    end
  end
  for i=1,96 do bins[i]=(bins[i]/peak)^.5 end
  return bins
end
function V.preview(p,gc)
  local w,h=gc.width,gc.height
  p.vw=w; p.vh=h
  box(gc,bg,0,0,w,h)
  if not p.after then label(gc,dim,"Aseprite CC",10,10);return end
  local img=p.after
  local iw,ih=p.s.width,p.s.height
  local height=h-(p.hist and 23 or 0)
  local fit=min((w-6)/iw,(height-6)/ih)
  p.fitScale=fit>1 and floor(fit) or fit
  local scale=p.zoom or p.fitScale
  local dw,dh=max(1,floor(iw*scale)),max(1,floor(ih*scale))
  local x,y=floor((w-dw)/2+p.dx),floor((height-dh)/2+p.dy)
  local left,top,right,bottom=max(0,x),max(0,y),min(w,x+dw),min(height,y+dh)
  for yy=top,bottom-1,8 do
    for xx=left,right-1,8 do
      box(gc,((xx-left+yy-top)//8)%2==0 and low or high,xx,yy,min(8,right-xx),min(8,bottom-yy))
    end
  end
  gc.antialias=false
  gc:save()
  gc:beginPath();gc:rect(Rectangle(0,0,w,height));gc:clip()
  local function draw(src) gc:drawImage(src,0,0,src.width,src.height,x,y,dw,dh) end
  if p.split and p.before then
    local line=floor(p.split*w)
    gc:save()
    gc:beginPath();gc:rect(Rectangle(0,0,line,height));gc:clip()
    draw(p.before)
    gc:restore()
    gc:save()
    gc:beginPath();gc:rect(Rectangle(line,0,w-line,height));gc:clip()
    draw(img)
    gc:restore()
    box(gc,accent,line,0,1,height)
    local before,after=tr("Before"),tr("After")
    local rightX=w-gc:measureText(after).width-10
    box(gc,bg,2,2,gc:measureText(before).width+8,12);label(gc,fg,before,6,4)
    box(gc,bg,rightX,2,w-rightX-2,12);label(gc,fg,after,rightX+4,4)
  else draw(img) end
  gc:restore()
  if p.hist and p.bins then
    box(gc,bg,0,height,w,23)
    for i,b in ipairs(p.bins) do
      local x1,x2=floor((i-1)*w/96),floor(i*w/96)
      local bar=floor(19*b+.5)
      box(gc,(i==1 or i==96) and col(246,164,103) or accent,x1,h-2-bar,max(1,x2-x1-1),bar)
    end
  end
  p.painted=true
end
function V.stack(p,gc,defs)
  local w,h=gc.width,gc.height
  box(gc,bg,0,0,w,h)
  local list=p.target.stack
  if #list==0 then
    label(gc,fg,tr("Add your first filter"),9,9)
    label(gc,dim,tr("Filters run from top to bottom"),9,25)
  end
  p.rows=max(1,h//16)
  p.scroll=min(p.scroll,max(0,#list-p.rows))
  for i=p.scroll+1,min(#list,p.scroll+p.rows) do
    local f=list[i]
    local y=(i-p.scroll-1)*16
    if i==p.index then box(gc,selected,0,y,w,16);box(gc,accent,0,y,2,16) end
    box(gc,f.on and accent or dim,7,y+5,7,7)
    if not f.on then box(gc,bg,8,y+6,5,5) end
    label(gc,f.on and fg or dim,i.."   "..tr(defs[f.kind].name),20,y+4)
    local text=(f.mask and "M  " or "")..(f.first and tr("F. ")..(f.first==f.last and f.first or f.first.."-"..f.last).."  " or "")..f.mix.."%"
    label(gc,dim,text,w-gc:measureText(text).width-10,y+4)
  end
  if #list>p.rows then
    box(gc,accent,w-3,floor(h*p.scroll/#list),2,max(2,floor(h*p.rows/#list)))
  end
end
function V.control(p,gc,C)
  local f=p:fx()
  if not f then return end
  local w,h=gc.width,gc.height
  p.controlWidth=w;p.controlHeight=h
  box(gc,bg,0,0,w,h)
  if f.kind=="curve" then
    local channel=f.values[1]
    local ink=({accent,col(255,123,128),col(132,218,122),col(121,175,255)})[channel+1]
    for i=1,3 do
      box(gc,low,w*i//4,0,1,h);box(gc,low,0,h*i//4,w,1)
    end
    local op=C.compile{kind=f.kind,mix=100,values=f.values}
    for x=0,w-1 do
      local v=x/(w-1)
      local y=select(max(1,channel),op(v,v,v))
      box(gc,ink,x,floor((1-y)*(h-2)),1,2)
    end
    for i=0,4 do
      box(gc,fg,1+floor(i*(w-6)/4),floor((1-f.values[i+2]/255)*(h-5)),4,4)
    end
    label(gc,ink,({"RGB","R","G","B"})[channel+1],6,4)
  elseif f.kind=="hsl" or f.kind=="grade" then
    local rows=f.kind=="hsl" and 1 or 3
    local height=floor(h/rows)
    for x=0,w-1,2 do
      local hue=x*360/w
      local value=1
      if rows==1 and math.abs((hue-f.values[1]+180)%360-180)>f.values[2] then value=.4 end
      local c=Color{h=hue,s=.8,v=value}
      for i=1,rows do box(gc,c,x,(i-1)*height+2,2,height-4) end
    end
    for i=1,rows do
      local x=floor(f.values[2*i-1]*(w-1)/359)
      box(gc,bg,x-2,(i-1)*height,5,height)
      box(gc,fg,x-1,(i-1)*height,3,height)
    end
  end
end
return V
