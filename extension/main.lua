local I=require("i18n")
local tr=I.text
local panel
local Panel=require("panel")
function init(plugin)
  plugin:newCommand{
    id="AsepriteCC",title="Aseprite CC...",group="edit_fx",
    onenabled=function() return app.sprite~=nil end,
    onclick=function()
      if panel and not panel.closed then
        if app.sprite==panel.s then panel.d:close();return end
        panel.d:close()
      end
      if not app.sprite then return end
      if app.sprite.colorMode~=ColorMode.RGB then
        if app.alert{title="Aseprite CC",text=tr("This adjustment requires an RGB copy."),buttons={tr("Create Copy"),tr("Cancel")}}~=1 then return end
        local copy=Sprite(app.sprite)
        app.sprite=copy
        app.command.ChangePixelFormat{format="rgb",ui=false}
      end
      local ok,result=pcall(Panel.open,plugin,app.sprite,function() panel=nil end)
      if ok then panel=result else app.alert{title="Aseprite CC",text=tostring(result)} end
    end
  }
end
function exit(plugin)
  if panel and not panel.closed then panel.d:close() end
end
