-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Reference only the fitted native source. No tuning values or tyre mutations.
local M={}
function M.attach(st,model,parts,catalog)
 if not (st.nativeAero and catalog and catalog.nativeTyres) then return st end
 if st.engineKind and st.engineKind.kind=='automation' then return st end
 local sources=catalog.nativeTyres.sources or {};local axles={}
 for _,name in pairs(parts or {}) do
  local info=(catalog.parts or {})[name]
  local source=sources[model..'/'..(info and info.stockPart or name)]
  if source and source.native==true and source.model==model then
   if axles[source.axle] and axles[source.axle].part~=source.part then return st end
   axles[source.axle]=source
  end
 end
 local refs={}
 for _,w in ipairs(st.wheels or {}) do
  local a=tostring(w.name):sub(1,1)=='F' and 'front' or 'rear'
  local src=axles[a]
  if not src then return st end
  refs[#refs+1]={name=w.name,noLoadCoef=(src.coefficients or {}).noLoadCoef,tireWidth=(src.tireWidthMM or 0)/1000}
 end
 st.nativeTyreReference=refs
 return st
end
return M
