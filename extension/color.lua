local I=require("i18n")
local tr=I.text
-- Slider values stay integral in the document. EV and gamma use hundredths.
local C = {types={}, defs={}}
local function def(id,name,fields)
  C.types[#C.types+1]=id
  C.defs[id]={name=name,fields=fields}
end
def("light","Light",{{"Exposure ×0.01 EV",-500,500},{"Contrast"},{"Shadows"},{"Highlights"},{"Blacks"},{"Whites"}})
def("color","White Balance",{{"Temperature"},{"Tint"},{"Saturation"},{"Vibrance"},{"Hue Shift °",-180,180}})
def("levels","Levels",{{"Input Black",0,254},{"Input White",1,255,255},{"Gamma ×0.01",10,400,100},{"Output Black",0,255},{"Output White",0,255,255}})
def("curve","Curves",{{"Channel RGB/R/G/B",0,3},{"0",0,255},{"64",0,255,64},{"128",0,255,128},{"192",0,255,192},{"255",0,255,255}})
def("hsl","HSL Range",{{"Hue °",0,359},{"Half Width °",1,180,45},{"Hue Shift °",-180,180},{"Saturation"},{"Lightness"},{"Softness",0,100,60}})
def("grade","Color Grading",{{"Shadow Hue °",0,359,210},{"Shadow Strength",0,100},{"Midtone Hue °",0,359,30},{"Midtone Strength",0,100},{"Highlight Hue °",0,359,45},{"Highlight Strength",0,100}})
def("lift","Lift / Gamma / Gain",{{"Lift"},{"Gamma ×0.01",10,400,100},{"Gain %",0,300,100},{"Offset"},{"Channel RGB/R/G/B",0,3}})
def("mix","Channel Mixer",{{"Output R/G/B",1,3,1},{"Red Input"},{"Green Input"},{"Blue Input"},{"Offset"}})
def("bw","Black and White",{{"Red",-200,200,21},{"Green",-200,200,72},{"Blue",-200,200,7}})
def("grad","Gradient Map",{{"Shadows • R",0,255,24},{"Shadows • G",0,255,24},{"Shadows • B",0,255,55},{"Highlights • R",0,255,255},{"Highlights • G",0,255,210},{"Highlights • B",0,255,130}})
def("pixel","Posterize RGB",{{"Level Count",2,256,8}})
def("tone","Luminance Mask",{{"From",0,255},{"To",0,255,255},{"Softness",0,128,12},{"Exposure ×0.01 EV",-500,500},{"Saturation"}})
function C.new(kind)
  local f={kind=kind,on=true,mix=100,values={}}
  for i,v in ipairs(C.defs[kind].fields) do f.values[i]=v[4] or 0 end
  return f
end
function C.copy(t)
  if type(t)~="table" then return t end
  local a={}
  for k,v in pairs(t) do a[k]=C.copy(v) end
  return a
end
local min,max,abs,floor=math.min,math.max,math.abs,math.floor
local function clamp(x) return min(1,max(0,x)) end
local function smooth(x) x=clamp(x); return x*x*(3-2*x) end
local function linear(x) return x<=.04045 and x/12.92 or ((x+.055)/1.055)^2.4 end
local function srgb(x) return x<=.0031308 and 12.92*x or 1.055*x^(1/2.4)-.055 end
local function luma(r,g,b) return .2126*r+.7152*g+.0722*b end
local function sat(r,g,b,s)
  local y=luma(r,g,b)
  return y+(r-y)*s,y+(g-y)*s,y+(b-y)*s
end
local function hsl(r,g,b)
  local lo,hi=min(r,g,b),max(r,g,b)
  local d,l=hi-lo,(hi+lo)/2
  if d==0 then return 0,0,l end
  local h
  if hi==r then h=(g-b)/d%6 elseif hi==g then h=(b-r)/d+2 else h=(r-g)/d+4 end
  return h*60,d/(1-abs(2*l-1)),l
end
local function rgb(h,s,l)
  local a=s*min(l,1-l)
  local function at(n)
    local k=(n+h/30)%12
    return l-a*max(-1,min(k-3,9-k,1))
  end
  return at(0),at(8),at(4)
end
local function channel(fn,c)
  return function(r,g,b)
    if c==1 then return fn(r),g,b elseif c==2 then return r,fn(g),b elseif c==3 then return r,g,fn(b) end
    return fn(r),fn(g),fn(b)
  end
end
local function kernel(f)
  local k,v=f.kind,f.values
  if k=="light" then
    local ev,contrast=2^(v[1]/100),2^(v[2]/65)
    return function(r,g,b)
      local y=luma(r,g,b)
      local d=(v[3]*(1-y)^2+v[4]*y*y)*y*(1-y)/55+(v[5]*(1-y)^4+v[6]*y^4)/250
      local function adjust(x) return (srgb(linear(x)*ev)-.5)*contrast+.5+d end
      return adjust(r),adjust(g),adjust(b)
    end
  elseif k=="color" then
    return function(r,g,b)
      r,g,b=r*(1+v[1]*.004+v[2]*.002),g*(1-v[2]*.004),b*(1-v[1]*.004+v[2]*.002)
      if v[5]~=0 then
        local h,s,l=hsl(clamp(r),clamp(g),clamp(b))
        r,g,b=rgb(h+v[5],s,l)
      end
      return sat(r,g,b,max(0,1+v[3]/100+v[4]/100*(1-clamp(max(r,g,b)-min(r,g,b)))))
    end
  elseif k=="levels" then
    return channel(function(x)
      return (v[4]+(v[5]-v[4])*clamp((x*255-v[1])/max(1,v[2]-v[1]))^(100/v[3]))/255
    end)
  elseif k=="curve" then
    -- Monotone cubic Hermite interpolation through five knots.
    local d,m={},{}
    for i=1,4 do d[i]=(v[i+2]-v[i+1])/(i==4 and 63 or 64) end
    m[1],m[5]=d[1],d[4]
    for i=2,4 do m[i]=d[i-1]*d[i]<=0 and 0 or 2*d[i-1]*d[i]/(d[i-1]+d[i]) end
    return channel(function(x)
      local j=min(3,floor(x*255/64))
      local w=j==3 and 63 or 64
      local t=(x*255-j*64)/w
      return (v[j+2]+(v[j+3]-v[j+2])*smooth(t)+w*t*(1-t)*((1-t)*m[j+1]-t*m[j+2]))/255
    end,v[1])
  elseif k=="hsl" then
    return function(r,g,b)
      local h,s,l=hsl(r,g,b)
      local w=smooth((1-abs((h-v[1]+180)%360-180)/v[2])/max(.0001,v[6]/100))
      if w==0 or s==0 then return r,g,b end
      return rgb(h+v[3]*w,clamp(s*(1+v[4]*w/100)),clamp(l+v[5]*w/200))
    end
  elseif k=="grade" then
    local colors={}
    for i=1,5,2 do
      local r,g,b=rgb(v[i],1,.5)
      local y=luma(r,g,b)
      colors[i]={r-y,g-y,b-y}
    end
    return function(r,g,b)
      local y=luma(r,g,b)
      local a,m,h=(1-y)^2*v[2]/200,2*y*(1-y)*v[4]/200,y^2*v[6]/200
      local function bias(j) return a*colors[1][j]+m*colors[3][j]+h*colors[5][j] end
      return r+bias(1),g+bias(2),b+bias(3)
    end
  elseif k=="lift" then
    return channel(function(x) return max(0,x+(1-x)*v[1]/100)^(100/v[2])*v[3]/100+v[4]/100 end,v[5])
  elseif k=="mix" then
    return function(r,g,b)
      local delta=(v[2]*r+v[3]*g+v[4]*b+v[5])/100
      return r+(v[1]==1 and delta or 0),g+(v[1]==2 and delta or 0),b+(v[1]==3 and delta or 0)
    end
  elseif k=="bw" then
    return function(r,g,b) local y=(r*v[1]+g*v[2]+b*v[3])/100; return y,y,y end
  elseif k=="grad" then
    return function(r,g,b)
      local y=luma(r,g,b)
      return (v[1]*(1-y)+v[4]*y)/255,(v[2]*(1-y)+v[5]*y)/255,(v[3]*(1-y)+v[6]*y)/255
    end
  elseif k=="pixel" then
    local n=v[1]-1
    return channel(function(x) return floor(x*n+.5)/n end)
  elseif k=="tone" then
    local ev=2^(v[4]/100)
    return function(r,g,b)
      local y=255*luma(r,g,b)
      local w=smooth(1+min(y-v[1],v[2]-y)/max(.001,v[3]))
      local function lit(x) return srgb(linear(x)*(1+(ev-1)*w)) end
      return sat(lit(r),lit(g),lit(b),1+w*v[5]/100)
    end
  end
  error(tr("Unknown filter."))
end
function C.compile(f)
  local fn=kernel(f)
  local t=f.mix/100
  return function(r,g,b)
    local x,y,z=fn(r,g,b)
    return r+(clamp(x)-r)*t,g+(clamp(y)-g)*t,b+(clamp(z)-b)*t
  end
end
-- Immutable canvas-space selection as horizontal runs, independent of the current selection.
function C.selection(sprite)
  local sel=sprite.selection
  assert(not sel.isEmpty,tr("Make a selection first."))
  local b=sel.bounds
  local spans={}
  local x1,x2=max(0,b.x),min(sprite.width,b.x+b.width)
  for y=max(0,b.y),min(sprite.height,b.y+b.height)-1 do
    local start
    for x=x1,x2 do
      if x<x2 and sel:contains(Point(x,y)) then start=start or x
      elseif start then
        spans[#spans+1]=y; spans[#spans+1]=start; spans[#spans+1]=x
        start=nil
      end
    end
  end
  assert(#spans>0,tr("The selection is outside the canvas."))
  return spans
end
function C.active(f,n)
  return f.on and f.mix>0 and (not f.first or (n>=f.first and n<=f.last))
end
-- One conversion per distinct RGBA value and mask membership. Image.bytes is RGBA on Aseprite RGB.
function C.apply(img,stack,n,ox,oy,proxy)
  if not stack or #stack==0 then return img end
  local ops,rows={},{}
  local masked=false
  for _,f in ipairs(stack) do
    if C.active(f,n) then
      local id=#ops+1
      ops[id]=C.compile(f)
      if f.mask then
        masked=true
        local map={}
        rows[id]=map
        for j=1,#f.mask,3 do
          local y=f.mask[j]-(oy or 0)
          local left,right=f.mask[j+1]-(ox or 0),f.mask[j+2]-(ox or 0)
          if proxy then
            local nextRow=math.ceil((y+1)*proxy.sy)
            y=math.ceil(y*proxy.sy)
            if y>=nextRow then y=-1 end
            left,right=math.ceil(left*proxy.sx),math.ceil(right*proxy.sx)
          end
          if y>=0 and y<img.height then
            local row=map[y] or {}; map[y]=row
            for x=max(0,left),min(img.width,right)-1 do row[x]=true end
          end
        end
      end
    end
  end
  if #ops==0 then return img end
  local cache={}
  local function pixel(s,x,y)
    local r,g,b,a=s:byte(1,4)
    if a==0 then return s end
    r,g,b=r/255,g/255,b/255
    for i,op in ipairs(ops) do
      if not rows[i] or (rows[i][y] and rows[i][y][x]) then r,g,b=op(r,g,b) end
    end
    return string.char(floor(r*255+.5),floor(g*255+.5),floor(b*255+.5),a)
  end
  local out=img:clone()
  if not masked then
    setmetatable(cache,{__index=function(t,s) local v=pixel(s); t[s]=v; return v end})
    out.bytes=img.bytes:gsub("....",cache)
  else
    local w=img.width
    out.bytes=img.bytes:gsub("()(....)",function(i,s)
      local p=(i-1)//4
      return pixel(s,p%w,p//w)
    end)
  end
  return out
end
return C
