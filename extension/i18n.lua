-- English strings are the source text and fallback. The host owns the language setting.
local ru=require("ru")
local I={}
function I.language()
  local id=(app.preferences.general.language or "en"):lower()
  return (id=="ru" or id:match("^ru[-_]")) and "ru" or "en"
end
function I.text(english)
  return I.language()=="ru" and ru[english] or english
end
function I.searchTerms(english)
  return english.." "..(ru[english] or "")
end
return I
