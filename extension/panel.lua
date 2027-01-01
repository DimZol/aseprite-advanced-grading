local I=require("i18n")
local tr=I.text
local C=require("color")
local M=require("smart")
local V=require("view")
local P={}
P.__index=P
local clipboard
local floor,min,max=math.floor,math.min,math.max
local function indexOf(a,s)
  for i,v in ipairs(a) do if v==s then return i end end
end
local function clean(err)
  return tostring(err):gsub("^.-%.lua:%d+: ","")
end
local function clipText(str,n)
  local at=utf8.offset(str,n+1)
  return at and str:sub(1,at-1).."..." or str
end
local function confirm(s)
  return app.alert{title="Aseprite CC",text=s,buttons={tr("Yes"),tr("Cancel")}}==1
end
-- Input (including mouse moves) can arrive before the next timer tick.
function P:checkSource()
  if not self.s.isValid then self.d:close();return false end
  local paused=app.sprite~=self.s
  if paused~=self.paused then
    self.paused=paused
    self.drag=nil;self.dragFX=false;self.controlDown=false;self.knot=nil
    self.labels.active=paused and "Return to Source" or "Active Layer"
    self.d:modify{id="active",text=tr(self.labels.active)}
    if paused then
      self:sync()
      self:status(tr("Paused • return to the source document"))
    else
      self.invalid=true
    end
  end
  return not paused
end
function P:activate()
  if self.busy or self.closed then return end
  if self.paused or app.sprite~=self.s then
    if self.s.isValid then app.sprite=self.s end
    self:tick()
    return
  end
  self:call(function()
    local t=app.layer and self.model.byId[app.layer.id]
    assert(t,tr("Select a source layer in the timeline."))
    self:choose(t,1)
  end)
end
function P:call(fn)
  if self.busy or self.closed or not self:checkSource() then return end
  self.busy=true
  local ok,err=pcall(function()
    if self.invalid then self:reload(true) end
    fn()
  end)
  self.busy=false
  if not ok then
    self.lastError=clean(err)
    self:status(self.lastError)
    app.tip(self.lastError,4)
  end
end
function P:status(str)
  if str~=self.lastStatus then
    self.lastStatus=str
    self.d:modify{title="Aseprite CC   |   "..clipText(str,40)}
  end
end
function P:reload(preserve)
  local old=self.model
  local m=M.read(self.s)
  if old and preserve then
    for _,t in ipairs(old.targets) do
      if t.dirty and m.byId[t.id] then
        local dest=m.byId[t.id]
        dest.stack=t.stack
        dest.dirty=true
      end
    end
  end
  self.invalid=false
  self.model=m
  self.before=nil
  self.names={}
  for i,t in ipairs(m.targets) do
    self.names[i]=i.."  "..clipText(t.title,26)..(t.locked and " "..tr("[locked]") or "")
  end
  local active=app.layer and m.byId[app.layer.id]
  local pick=(self.target and m.byId[self.target.id]) or active
  if not pick or (not self.target and m.stored and #pick.stack==0) then
    for _,t in ipairs(m.targets) do if #t.stack>0 then pick=t;break end end
  end
  self:choose(pick or m.byId.master,self.index or 1)
end
function P:choose(t,i)
  self.target=t
  self.index=max(1,min(i or 1,#t.stack))
  self.scroll=max(0,self.index-(self.rows or 3))
  self:sync()
end
function P:fx() return self.target.stack[self.index] end
function P:change()
  assert(not self.target.locked,tr("The selected layer is locked."))
  self.target.dirty=true
  self.pending=true
end
function P:sync()
  local d=self.d
  local t=self.target
  local f=self:fx()
  local active=not self.paused
  local enabled=active and not t.locked
  local edit=enabled and f~=nil
  self.updating=true
  d:modify{id="target",enabled=active,options=self.names,option=self.names[indexOf(self.model.targets,t)]}
  for _,id in ipairs{"list","control","stack","bake","export","hist","split"} do d:modify{id=id,enabled=active} end
  d:modify{id="hist",selected=self.hist}
  d:modify{id="split",selected=self.split~=nil}
  d:modify{id="add",enabled=enabled}
  for _,id in ipairs{"duplicate","delete","reset","frames","mask","mix"} do d:modify{id=id,enabled=edit} end
  d:modify{id="source",enabled=active and self.model.view=="smart"}
  d:modify{id="smart",enabled=active and (self.model.stored or M.has(self.model))}
  d:modify{id="mix",value=f and f.mix or 100}
  d:modify{id="mask",text=f and f.mask and tr("Remove Mask") or tr("Use Selection")}
  local range=tr("All Frames")
  if f and f.first then
    range=f.first==f.last and tr("Frame %d"):format(f.first) or tr("Frames %d–%d"):format(f.first,f.last)
  end
  d:modify{id="frames",text=range}
  local fields=f and C.defs[f.kind].fields or {}
  d:modify{id="control",visible=f and (f.kind=="curve" or f.kind=="grade" or f.kind=="hsl") or false}
  for j=1,6 do
    local field=fields[j]
    d:modify{id="caption"..j,text=field and tr(field[1]) or "",visible=field~=nil}
    if field then
      d:modify{id="s"..j,min=field[2] or -100,max=field[3] or 100,value=f.values[j],enabled=edit,visible=true}
    else d:modify{id="s"..j,visible=false} end
  end
  self.updating=false
  self.pending=true
  d:repaint()
end
function P:update(full)
  local n=app.frame.frameNumber
  local proxy
  if not full then proxy=M.proxy(self.model,n) end
  if self.frame~=n or proxy~=self.proxy then self.before=nil end
  self.proxy=proxy
  self.frame=n
  if self.split and not self.before then self.before=M.render(self.model,n,true,proxy) end
  self.after=M.render(self.model,n,false,proxy)
  self.bins=self.hist and V.histogram(self.after) or nil
  local dirty=false
  for _,t in ipairs(self.model.targets) do if t.dirty then dirty=true end end
  local state=self.model.view=="smart" and "Smart" or tr("Sources")
  local profile=self.s.colorSpace and self.s.colorSpace.name or ""
  local warning=profile~="" and profile~="sRGB" and " • "..tr("sRGB processing") or ""
  if self.target.visible==false then warning=" • "..tr("hidden") end
  self:status(state.."   "..n.."/"..#self.s.frames..(dirty and "   • "..tr("draft") or "")..(proxy and "  ~" or "")..warning)
  self.settle=proxy and 7 or nil
  self.pending=false
  self.d:repaint()
end
function P:tick()
  if self.closed or self.busy then return end
  local lang=I.language()
  if lang~=self.language then
    self.language=lang
    self.updating=true
    for id,text in pairs(self.labels) do self.d:modify{id=id,text=tr(text)} end
    self.updating=false
    if self.paused then self:status(tr("Paused • return to the source document")) end
    self.invalid=true
  end
  if not self:checkSource() then return end
  local full=false
  if not (self.pending or self.invalid or self.frame~=app.frame.frameNumber) then
    if not self.settle then return end
    self.settle=self.settle-1
    if self.settle>0 then return end
    self.settle=nil
    full=true
  end
  self.busy=true
  local ok,err=pcall(function()
    if self.invalid then self:reload(true) end
    self:update(full)
  end)
  self.busy=false
  if not ok then
    self.lastError=clean(err)
    self.after=nil;self.pending=false;self.invalid=false
    self.frame=app.frame and app.frame.frameNumber
    self:status(self.lastError);self.d:repaint()
  end
end
function P:add(kind)
  local f=C.new(kind)
  f.first=app.frame.frameNumber;f.last=f.first
  if not self.s.selection.isEmpty then f.mask=C.selection(self.s) end
  self:change()
  local list=self.target.stack
  list[#list+1]=f
  self:choose(self.target,#list)
end
function P:move(index)
  local list=self.target.stack
  if index==self.index or index<1 or index>#list then return end
  self:change()
  table.insert(list,index,table.remove(list,self.index))
  self.index=index
  self:sync()
end
function P:scope(which)
  local f=self:fx()
  local a,b
  if which=="frame" then a=app.frame.frameNumber;b=a
  elseif which=="range" then
    local frames=app.range.frames
    assert(#frames>0,tr("Select frames in the timeline."))
    for _,fr in ipairs(frames) do
      local n=fr.frameNumber
      a=min(a or n,n); b=max(b or n,n)
    end
    assert(b-a+1==#frames,tr("Select a continuous range of frames."))
  end
  self:change()
  f.first=a;f.last=b
  self:sync()
end
function P:savePreset(name)
  assert(#self.target.stack>0,tr("Add a filter first."))
  assert(name:find("%S"),tr("Enter a name."))
  local presets=self.prefs.presets or {}
  local list=C.copy(self.target.stack)
  for _,f in ipairs(list) do f.mask=nil;f.first=nil;f.last=nil end
  presets[name]={version=1,stack=list}
  self.prefs.presets=presets
end
function P:presets()
  local presets=self.prefs.presets or {}
  local names={}
  for name in pairs(presets) do names[#names+1]=name end
  table.sort(names)
  local d=Dialog{title=tr("Presets • No Masks or Frame Ranges")}
  d:combobox{id="list",options=#names>0 and names or {tr("No presets")}}
   :newrow():button{id="load",text=tr("Append Stack"),enabled=#names>0 and not self.target.locked}
   :button{id="drop",text=tr("Delete"),enabled=#names>0}
   :separator{text=tr("Save Current Stack")}
   :entry{id="name",text=tr("My Preset")}
   :newrow():button{id="save",text=tr("Save"),enabled=#self.target.stack>0}
   :button{text=tr("Cancel")}:show()
  local data=d.data
  if data.load then
    local preset=presets[data.list]
    assert(preset.version==1,tr("Unknown preset version."))
    local stack=C.copy(M.valid(preset.stack))
    for _,f in ipairs(stack) do f.first=app.frame.frameNumber;f.last=f.first end
    self:append(stack)
  elseif data.save and (not presets[data.name] or confirm(tr("Replace this preset?"))) then self:savePreset(data.name)
  elseif data.drop and confirm(tr("Delete this preset?")) then presets[data.list]=nil;self.prefs.presets=presets end
end
function P:append(stack)
  self:change()
  local list=self.target.stack
  local i=#list+1
  for _,f in ipairs(stack) do list[#list+1]=C.copy(f) end
  self:choose(self.target,i)
end
function P:commit()
  M.commit(self.model)
  self:reload(false)
end
function P:source()
  M.sources(self.model)
  self:reload(true)
  if self.target.owner~=self.s then app.layer=self.target.owner
  else
    for _,t in ipairs(self.model.targets) do
      if t.owner~=self.s and not t.locked and t.visible and not t.children then app.layer=t.owner;break end
    end
  end
end
function P:bake()
  local copy=M.bake(self.model)
  app.tip(tr("Baked copy opened in a new tab"))
  return copy
end
function P:export()
  local dialog=Dialog{title=tr("CC • PNG Frame or Animated GIF")}
  local name=app.fs.fileTitle(self.s.filename)
  if name=="" then name="sprite" end
  dialog:file{id="file",save=true,filename=app.fs.joinPath(app.fs.filePath(self.s.filename),name.."-cc.png"),
    filetypes={"png","gif"},entry=true}
    :newrow():button{id="ok",text=tr("Export")}:button{text=tr("Cancel")}:show()
  if dialog.data.ok then
    M.export(self.model,dialog.data.file,app.frame.frameNumber)
    self:status(tr("Export complete"))
  end
end
function P:toggleSize()
  local w,h=app.window.width,app.window.height
  if self.restoreBounds then
    local b=self.restoreBounds
    local bw,bh=min(w,b.width),min(h,b.height)
    self.d.bounds=Rectangle(max(0,min(w-bw,b.x)),max(0,min(h-bh,b.y)),bw,bh)
    self.restoreBounds=nil
  else
    self.restoreBounds=self.d.bounds
    self.d.bounds=Rectangle(0,0,w,h)
  end
  self.labels.expand=self.restoreBounds and "Restore" or "Expand"
  self.d:modify{id="expand",text=tr(self.labels.expand)}
  self.d:repaint()
end
function P:zoomBy(direction)
  local z=self.zoom or self.fitScale or 1
  if direction>0 then self.zoom=min(64,z<1 and min(1,z*2) or floor(z)+1)
  else self.zoom=max(.03125,z<=1 and z/2 or math.ceil(z)-1) end
  self.d:repaint()
end
function P:control(ev)
  local f=self:fx()
  if not f or self.target.locked or not self.controlWidth then return end
  local x=max(0,min(1,ev.x/(self.controlWidth-1)))
  local y=max(0,min(1,ev.y/(self.controlHeight-1)))
  local i,value
  if f.kind=="curve" then
    self.knot=self.knot or floor(4*x+.5)+2
    i=self.knot;value=floor(255*(1-y)+.5)
  elseif f.kind=="grade" or f.kind=="hsl" then
    i=f.kind=="grade" and 1+2*min(2,floor(y*3)) or 1
    value=floor(359*x+.5)
  else return end
  f.values[i]=value
  self.d:modify{id="s"..i,value=value}
  self:change()
end
function P:close()
  if self.closed then return end
  self.closed=true
  if self.timer then self.timer:stop() end
  if self.s.isValid then
    for _,listener in ipairs(self.listeners) do self.s.events:off(listener) end
  end
  local b=self.restoreBounds or self.d.bounds
  self.prefs.rect={x=b.x,y=b.y,w=b.width,h=b.height}
  self.prefs.hist=self.hist
  if self.onclose then self.onclose() end
end
local function lower(s)
  local out={}
  for _,n in utf8.codes(s:lower()) do
    out[#out+1]=utf8.char(n==1025 and 1105 or (n>=1040 and n<=1071 and n+32 or n))
  end
  return table.concat(out)
end
local function menu(items,title,search)
  local m=Dialog{title=title}
  if search then
    m:entry{id="query",label=tr("Search"),focus=true,onchange=function()
      local q=lower(m.data.query)
      for i,item in ipairs(items) do
        m:modify{id="b"..i,visible=lower(item[4]):find(q,1,true)~=nil}
      end
    end}
  end
  for i,item in ipairs(items) do
    m:newrow():button{id="b"..i,text=item[1],enabled=item[3]~=false}
  end
  m:newrow():button{text=tr("Cancel")}:show{autoscrollbars=true}
  local data=m.data
  for i,item in ipairs(items) do
    if data["b"..i] and item[3]~=false then item[2]();return end
  end
end
function P:build()
  local p=self
  -- Keep the original text so a host language change can update the open dialog in place.
  local function caption(id,english)
    p.labels[id]=english
    return tr(english)
  end
  local function action(fn)
    return function(ev)
      if not p.updating then p:call(function() fn(ev) end) end
    end
  end
  local d=Dialog{title="Aseprite CC",resizeable=true,autofit=0,onclose=function() p:close() end}
  self.d=d
  local function modify(id,fn)
    return action(function() p:change();fn(p:fx(),d.data[id]) end)
  end
  local function drag(ev)
    if not p.drag then return end
    if p.drag.pan then
      p.dx=p.drag.dx+ev.x-p.drag.x;p.dy=p.drag.dy+ev.y-p.drag.y
    else p.split=max(0,min(1,ev.x/p.vw)) end
    d:repaint()
  end
  local preview={id="preview",width=190,height=290,onpaint=function(ev) V.preview(p,ev.context) end,
      onmousedown=function(ev)
        p.drag={x=ev.x,y=ev.y,dx=p.dx,dy=p.dy,pan=not p.split or ev.shiftKey}
        drag(ev)
      end,onmousemove=drag,onmouseup=function() p.drag=nil end,
      onwheel=function(ev) p:zoomBy(-ev.deltaY) end}
  d:tab{id="adjustments",text=caption("adjustments","Adjustments")}
   :newrow():combobox{id="target",options={tr("Master • Scene")},onchange=action(function()
      local t=p.model.targets[indexOf(p.names,d.data.target)]
      if t then p:choose(t,1) end
    end)}
   :samerow():button{id="active",text=caption("active","Active Layer"),onclick=function() p:activate() end}
   :newrow():check{id="split",text=caption("split","Before / After"),onclick=action(function() p.split=d.data.split and .5 or nil;p.pending=true end)}
   :check{id="hist",text=caption("hist","Histogram"),selected=p.hist,onclick=action(function() p.hist=d.data.hist;p.pending=true end)}
   :samerow():button{id="fit",text=caption("fit","Fit"),onclick=function() p.zoom=nil;p.dx=0;p.dy=0;d:repaint() end}
   :button{text="1:1",onclick=function() p.zoom=1;p.dx=0;p.dy=0;d:repaint() end}
   :button{id="expand",text=caption("expand","Expand"),onclick=function() p:toggleSize() end}
   :newrow():canvas{id="list",width=284,height=48,onpaint=function(ev) if p.target then V.stack(p,ev.context,C.defs) end end,
      onmousedown=action(function(ev)
        local j=p.scroll+ev.y//16+1
        if not p.target.stack[j] then return end
        p.index=j
        if ev.x<18 and not p.target.locked then p:change();p:fx().on=not p:fx().on
        else p.dragFX=not p.target.locked end
        p:sync()
      end),
      onmousemove=action(function(ev)
        if p.dragFX then p:move(p.scroll+ev.y//16+1) end
      end),onmouseup=function() p.dragFX=false end,
      onwheel=function(ev) p.scroll=max(0,p.scroll+ev.deltaY);d:repaint() end}
   :newrow():button{id="add",text=caption("add","+ Filter"),onclick=action(function()
      local items={}
      local aliases={light="exposure contrast shadows highlights",color="temperature tint saturation vibrance",
        grade="color grading",curve="curves",bw="black white mono",grad="gradient map",pixel="posterize"}
      for _,k in ipairs(C.types) do
        local def=C.defs[k]
        local terms=I.searchTerms(def.name).." "..k.." "..(aliases[k] or "")
        for _,field in ipairs(def.fields) do terms=terms.." "..I.searchTerms(field[1]) end
        items[#items+1]={tr(def.name),function() p:add(k) end,true,terms}
      end
      menu(items,tr("Add Filter"),true)
    end)}
   :button{id="duplicate",text=caption("duplicate","Duplicate"),onclick=action(function() p:append({p:fx()}) end)}
   :button{id="delete",text=caption("delete","Delete"),onclick=action(function()
      p:change();table.remove(p.target.stack,p.index);p:choose(p.target,p.index)
    end)}
   :button{id="stack",text=caption("stack","Stack..."),onclick=action(function()
      menu({
        {tr("Presets..."),function() p:presets() end},
        {tr("Copy Stack"),function() clipboard=C.copy(p.target.stack) end,#p.target.stack>0},
        {tr("Paste Stack"),function() p:append(clipboard) end,clipboard~=nil and not p.target.locked},
        {tr("Move Up"),function() p:move(p.index-1) end,p.index>1 and not p.target.locked},
        {tr("Move Down"),function() p:move(p.index+1) end,p.index<#p.target.stack and not p.target.locked},
        {tr("Discard Draft"),function() p:reload(false) end},
        {tr("Remove Smart"),function()
          if confirm(tr("Remove all filters and restore the source layers?")) then M.remove(p.model);p:reload(false) end
        end,p.model.stored==true}
      },tr("Filter Stack"))
    end)}
   :newrow():label{id="strength",text=caption("strength","Strength %"),hexpand=false}:samerow():slider{id="mix",min=0,max=100,value=100,onchange=modify("mix",function(f,v) f.mix=v end)}
   :newrow():canvas{id="control",width=284,height=42,onpaint=function(ev) V.control(p,ev.context,C) end,
     onmousedown=action(function(ev) p.controlDown=true;p:control(ev) end),
     onmousemove=action(function(ev) if p.controlDown then p:control(ev) end end),
     onmouseup=function() p.controlDown=false;p.knot=nil end}
  for i=1,6 do
    local id="s"..i
    d:newrow():label{id="caption"..i,text=tr("Parameter"),hexpand=false}:samerow():slider{id=id,min=-500,max=500,value=0,
      onchange=modify(id,function(f,v)
        f.values[i]=v
        if f.kind=="levels" and f.values[1]>=f.values[2] then
          if i==1 then f.values[2]=v+1 else f.values[1]=v-1 end
          p:sync()
        end
      end)}
  end
  d:newrow():button{id="frames",text=tr("All Frames"),onclick=action(function()
      menu({{tr("Current Frame"),function() p:scope("frame") end},
        {tr("Timeline Range"),function() p:scope("range") end},
        {tr("All Frames"),function() p:scope("all") end}},tr("Filter Scope"))
    end)}
   :button{id="mask",text=tr("Use Selection"),onclick=action(function()
      local f=p:fx()
      if f.mask then f.mask=nil else f.mask=C.selection(p.s) end
      p:change();p:sync()
    end)}
   :button{id="reset",text=caption("reset","Reset"),onclick=action(function()
      local f=p:fx();f.values=C.new(f.kind).values;f.mix=100;f.on=true;p:change();p:sync()
    end)}
   :newrow():button{id="source",text=caption("source","Sources"),onclick=action(function() p:source() end)}
   :button{id="smart",text="Smart",onclick=action(function() p:commit() end)}
   :button{id="bake",text=caption("bake","Bake"),onclick=action(function() p:bake() end)}
   :button{id="export",text=caption("export","Export"),onclick=action(function() p:export() end)}
   :button{id="close",text=caption("close","Close"),onclick=function() d:close() end}
  -- In API 42 endtabs switches back to the outer grid before reading
  -- hexpand. Insert the expanding canvas there, ahead of the fixed tab.
  local options=setmetatable({vexpand=true},{__index=function(opts,key)
    if key=="hexpand" then
      opts.hexpand=false
      d:newrow():canvas(preview)
      return false
    end
  end})
  d:endtabs(options)
  if rawget(options,"hexpand")==nil then d:newrow():canvas(preview) end
end
function P.open(plugin,s,onclose)
  local p=setmetatable({prefs=plugin.preferences,s=s,onclose=onclose,dx=0,dy=0,scroll=0,
    hist=plugin.preferences.hist~=false,paused=false,listeners={},labels={},language=I.language()},P)
  p:build()
  p:reload(false)
  local old=p.prefs.rect
  local bounds
  local size=p.d.sizeHint
  if old and old.w>=size.width and old.h>=size.height and old.x>=0 and old.y>=0 and old.x+old.w<=app.window.width and old.y+old.h<=app.window.height then
    bounds=Rectangle(old.x,old.y,old.w,old.h)
  else
    local w=min(app.window.width,max(size.width,min(960,floor(app.window.width*.88))))
    local h=min(app.window.height,max(size.height,min(660,app.window.height-24)))
    bounds=Rectangle((app.window.width-w)//2,(app.window.height-h)//2,w,h)
  end
  p.d:show{wait=false,autoscrollbars=true,bounds=bounds}
  for _,name in ipairs{"change","layername","layeropacity","layervisibility","layerblendmode"} do
    p.listeners[#p.listeners+1]=s.events:on(name,function()
      if not p.busy and not p.closed then p.invalid=true end
    end)
  end
  p.timer=Timer{interval=.04,ontick=function() p:tick() end}
  p.timer:start()
  p:tick()
  return p
end
return P
