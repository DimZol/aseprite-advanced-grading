local I=require("i18n")
local tr=I.text
local C=require("color")
local M={key="aseprite-cc"}
local function props(o) return o.properties(M.key) end
local function valid(stack)
  assert(type(stack)=="table",tr("Unknown stack format."))
  for _,f in ipairs(stack) do
    local def=C.defs[f.kind]
    assert(def and type(f.mix)=="number" and type(f.values)=="table" and #f.values==#def.fields,
      tr("Update Aseprite CC to read these filters."))
    for i,field in ipairs(def.fields) do
      local x=f.values[i]
      assert(type(x)=="number" and x>=(field[2] or -100) and x<=(field[3] or 100),tr("Invalid filter value."))
    end
  end
  return stack
end
M.valid=valid
local function addTarget(m,id,title,owner,field,locked)
  local t={id=id,title=title,owner=owner,field=field,locked=locked,stack=valid(props(owner)[field] or {})}
  m.byId[id]=t
  m.targets[#m.targets+1]=t
  return t
end
function M.read(s)
  assert(s and s.isValid,tr("Open a sprite."))
  assert(s.colorMode==ColorMode.RGB,tr("Create an RGB copy of the indexed or grayscale sprite first."))
  local p=props(s)
  assert(not p.schema or p.schema==1,tr("A newer version of Aseprite CC is required."))
  local m={s=s,targets={},byId={},view=p.view,stored=p.schema==1}
  addTarget(m,"master",tr("Master • Scene"),s,"master")
  addTarget(m,"all",tr("All Layers"),s,"all")
  local function scan(parent,depth,locked)
    local nodes={}
    for _,l in ipairs(parent.layers) do
      local data=props(l)
      if data.output then
        assert(depth==0 and not m.output and l.isImage and not l.isTilemap,tr("The CC layer was moved or duplicated. Undo the move or copy."))
        m.output=l
      else
        local lock=locked or not l.isEditable or l.isReference or l.isTilemap
        local text=string.rep("  ",depth)..(l.isGroup and "[+] " or "")..l.name
        local t=addTarget(m,l.id,text,l,"stack",lock)
        t.visible=l.isVisible or (p.view=="smart" and data.shown==true)
        t.top=depth==0
        if l.isGroup then t.children=scan(l,depth+1,lock) end
        nodes[#nodes+1]=t
      end
    end
    return nodes
  end
  m.roots=scan(s,0,false)
  return m
end
function M.has(m)
  for _,t in ipairs(m.targets) do if #t.stack>0 then return true end end
  return false
end
function M.proxy(m,n)
  local s=m.s
  local length=math.max(s.width,s.height)
  if length<=112 then return nil end
  if not m.small or m.small.frame~=n then
    local w,h=math.max(1,math.floor(s.width*96/length)),math.max(1,math.floor(s.height*96/length))
    m.small={frame=n,w=w,h=h,sx=w/s.width,sy=h/s.height,images={}}
  end
  return m.small
end
local function active(stack,n)
  for _,f in ipairs(stack) do if C.active(f,n) then return true end end
end
-- Assemble from immutable cel images. Never touch the document for previews.
function M.render(m,n,bypass,proxy)
  local s=m.s
  local function blank()
    if proxy then return Image(proxy.w,proxy.h,ColorMode.RGB) end
    return Image(s.spec)
  end
  local all=not bypass and m.byId.all.stack
  local function draw(nodes,dst)
    for _,t in ipairs(nodes) do
      local l=t.owner
      if t.visible and not l.isReference then
        local stack=not bypass and t.stack
        if t.children then
          if l.opacity~=nil or (stack and active(stack,n)) then
            local group=blank()
            draw(t.children,group)
            dst:drawImage(C.apply(group,stack,n,0,0,proxy),Point(0,0),l.opacity or 255,l.blendMode or BlendMode.NORMAL)
          else draw(t.children,dst) end
        else
          local cel=l:cel(n)
          if cel then
            assert(not l.isTilemap,tr("Hide the visible tilemap or rasterize a copy."))
            assert(cel.zIndex==0,tr("Custom Z-index detected. Use a flattened copy."))
            local pos=cel.position
            local img=cel.image
            if proxy then
              local copy=proxy.images[t.id]
              if not copy then
                copy=Image(img,Rectangle(-pos.x,-pos.y,s.width,s.height))
                copy:resize(proxy.w,proxy.h)
                proxy.images[t.id]=copy
              end
              img=copy;pos=Point(0,0)
            end
            img=C.apply(img,stack,n,pos.x,pos.y,proxy)
            if not t.locked then img=C.apply(img,all,n,pos.x,pos.y,proxy) end
            dst:drawImage(img,pos,math.floor((l.opacity*cel.opacity+127)/255),l.blendMode)
          end
        end
      end
    end
  end
  local out=blank()
  draw(m.roots,out)
  if bypass then return out end
  return C.apply(out,m.byId.master.stack,n,0,0,proxy)
end
local function current(m)
  assert(m.s.isValid and app.sprite==m.s,tr("The document changed. Reopen the panel."))
end
local function verifyOutput(m)
  if m.output then
    assert(not m.output.isEditable and props(m.output).output and m.output.parent==m.s,
      tr("The CC layer changed. Save your edits separately and lock the output layer."))
  end
end
local function writeStack(t)
  if not t.dirty then return end
  assert(not t.locked,tr("The layer is locked."))
  valid(t.stack)
  props(t.owner)[t.field]=#t.stack>0 and t.stack or nil
end
local function restore(m)
  if m.output then m.output.isVisible=false end
  for _,t in ipairs(m.roots) do
    local p=props(t.owner)
    if p.shown then t.owner.isVisible=true; p.shown=nil end
  end
end
function M.sources(m)
  current(m)
  assert(m.view=="smart",tr("Source layers are already visible."))
  app.transaction(tr("CC • Sources"),function()
    restore(m)
    props(m.s).view="edit"
  end)
end
function M.remove(m)
  current(m)
  assert(m.stored,tr("This document has no Smart filters."))
  verifyOutput(m)
  app.transaction(tr("CC • Remove Smart"),function()
    restore(m)
    if m.output then m.s:deleteLayer(m.output) end
    for _,t in ipairs(m.targets) do
      if t.owner~=m.s and props(t.owner).stack then t.owner.properties(M.key,{}) end
    end
    m.s.properties(M.key,{})
  end)
end
local function put(s,layer,n,img)
  local r=img:shrinkBounds(0)
  if r.width>0 and r.height>0 then
    return s:newCel(layer,n,Image(img,r),Point(r.x,r.y))
  elseif layer:cel(n) then s:deleteCel(layer,n) end
end
function M.commit(m)
  current(m)
  if not M.has(m) then return M.remove(m) end
  verifyOutput(m)
  local s=m.s
  app.transaction("CC • Smart",function()
    local cache=m.output or s:newLayer()
    cache.name="CC • Smart"
    cache.isEditable=true
    cache.isVisible=false
    cache.opacity=255
    cache.blendMode=BlendMode.NORMAL
    cache.stackIndex=#s.layers
    props(cache).output=true
    for n=1,#s.frames do put(s,cache,n,M.render(m,n)) end
    for _,t in ipairs(m.targets) do writeStack(t) end
    for _,t in ipairs(m.roots) do
      if t.visible then
        props(t.owner).shown=true
        t.owner.isVisible=false
      end
    end
    local p=props(s)
    p.schema=1
    p.view="smart"
    cache.isVisible=true
    cache.isEditable=false
  end)
end
-- Render a separate RGB sprite. The source timeline and links are never rewritten.
function M.bake(m,only)
  current(m)
  local s=m.s
  local first,last=only or 1,only or #s.frames
  local result=Sprite(s.spec)
  local ok,err=pcall(function()
    app.transaction(tr("CC • Bake"),function()
      local l=result.layers[1]
      l.name=tr("CC • Bake")
      for n=first,last do
        if n>first then result:newEmptyFrame() end
        result.frames[n-first+1].duration=s.frames[n].duration
        put(result,l,n-first+1,M.render(m,n))
      end
      if not only then
        for _,tag in ipairs(s.tags) do
          local dst=result:newTag(tag.fromFrame.frameNumber,tag.toFrame.frameNumber)
          dst.name=tag.name; dst.aniDir=tag.aniDir; dst.repeats=tag.repeats; dst.color=tag.color
        end
      end
    end)
  end)
  -- Sprite() activates the copy. Keep the editor and the panel on the source.
  if not ok then result:close() end
  app.sprite=s
  if not ok then error(err,0) end
  return result
end
function M.export(m,file,frame)
  assert(file and file~="",tr("Choose a file path."))
  local ext=app.fs.fileExtension(file):lower()
  assert(ext=="png" or ext=="gif",tr("Choose a PNG or GIF file."))
  assert(not app.fs.isFile(file),tr("File already exists. Choose a new name."))
  local copy=M.bake(m,ext=="png" and frame or nil)
  local ok,err=pcall(function()
    assert(copy:saveCopyAs(file) and app.fs.isFile(file) and app.fs.fileSize(file)>0,tr("Export failed."))
  end)
  copy:close()
  if app.sprite~=m.s then app.sprite=m.s end
  if not ok then error(err,0) end
end
return M
