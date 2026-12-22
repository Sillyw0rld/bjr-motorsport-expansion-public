-- SPDX-License-Identifier: AGPL-3.0-or-later
-- Copyright (c) 2026 Sillyw0rld
-- Coloured class badges in BeamNG's vehicle selector (Vue UI), Forza style:
-- a small script restyles names ending in a rating tag into a badge with
-- the class letter in its colour and the PI on white. It understands
--   "[C 478]"          one rating
--   "[A 601–671]"      a car tile's range within one class
--   "[E 230 | 556 B]"  a range across two classes: one mirrored tag, the
--                      low class on the left and the high class on the right,
--                      drawn tighter so the car name keeps room on its tile
-- It only adds its own elements and attributes; if it is not running, the
-- plain text tag remains. Shared by BJR:ME (classStyle) and BJR:ME PI.
local M = {}

-- class -> {background hex, text hex}
M.COLORS = {
    E = { "#8a96a3", "#ffffff" },
    D = { "#22b2e6", "#ffffff" },
    C = { "#f2c014", "#1a1a1a" },
    B = { "#f5841f", "#ffffff" },
    A = { "#e5333b", "#ffffff" },
    S = { "#9a4fe0", "#ffffff" },
    R = { "#2f63e6", "#ffffff" },
    P = { "#e33fa1", "#ffffff" },
    X = { "#36c24a", "#ffffff" },
}

-- idempotent: a second injection (UI reload aside) finds the flag and stops
local cachedJS
function M.js()
    if cachedJS then return cachedJS end
    local colors = {}
    for _, class in ipairs({ "E", "D", "C", "B", "A", "S", "R", "P", "X" }) do
        local c = M.COLORS[class]
        colors[#colors + 1] = string.format("%s:['%s','%s']", class, c[1], c[2])
    end
    cachedJS = [=[
(function(){try{
if(window.__raceprepBadges)return;window.__raceprepBadges=1;
var C={]=] .. table.concat(colors, ",") .. [=[};
var st=document.createElement('style');st.id='raceprep-badge-style';
st.textContent='.rp-badged{font-size:0!important}.rp-badged::before{content:attr(data-rp-name);font-size:var(--rp-fs,1em)}'+
'.rp-badge{display:inline-flex;align-items:stretch;flex:none;margin-left:.45em;border-radius:.3em;overflow:hidden;font-weight:800;'+
'line-height:1.35;font-size:.92em;vertical-align:middle;box-shadow:0 0 0 1.5px var(--rp-c),0 1px 3px rgba(0,0,0,.45)}'+
'.rp-badge .c{padding:0 .38em;letter-spacing:.02em}.rp-badge .p{background:#fff;color:#111;padding:0 .42em;font-variant-numeric:tabular-nums}'+
'.rp-badge .v{opacity:.45;padding:0 .28em;font-weight:600}'+
'.rp-badge.m{margin-left:.3em}.rp-badge.m .c,.rp-badge.m .p{padding:0 .26em}.rp-badge.m .v{padding:0 .12em}';
document.head.appendChild(st);
var RE=/^\s*([\s\S]*?)\s*\[([EDCBASRPX]) (\d{1,3})(?:\u2013(\d{1,3})| \| (\d{1,3}) ([EDCBASRPX]))?\]\s*$/;
function cls(k){var c=C[k]||['#888','#fff'];return '<span class="c" style="background:'+c[0]+';color:'+c[1]+'">'+k+'</span>';}
function apply(el,m){var nb=el.nextElementSibling;var has=nb&&nb.classList&&nb.classList.contains('rp-badge');
if(!el.classList.contains('rp-badged')){el.style.setProperty('--rp-fs',getComputedStyle(el).fontSize);el.classList.add('rp-badged');}
if(el.getAttribute('data-rp-name')!==m[1])el.setAttribute('data-rp-name',m[1]);
var key=[m[2],m[3],m[4]||'',m[5]||'',m[6]||''].join('|');
if(!has){nb=document.createElement('span');nb.className='rp-badge';el.parentNode.insertBefore(nb,el.nextSibling);}
if(nb.getAttribute('data-k')!==key){var c=C[m[2]]||['#888','#fff'];nb.setAttribute('data-k',key);nb.className=m[6]?'rp-badge m':'rp-badge';nb.style.setProperty('--rp-c',c[0]);
nb.innerHTML=m[6]?cls(m[2])+'<span class="p">'+m[3]+'<span class="v">|</span>'+m[5]+'</span>'+cls(m[6])
:cls(m[2])+'<span class="p">'+m[3]+(m[4]?'\u2013'+m[4]:'')+'</span>';}}
function checkBadged(el){var m=RE.exec(el.textContent||'');if(!m){el.classList.remove('rp-badged');el.removeAttribute('data-rp-name');
var nb=el.nextElementSibling;if(nb&&nb.classList.contains('rp-badge'))nb.remove();}else apply(el,m);}
function scan(root){if(!root||!root.isConnected||root.closest&&root.closest('#raceprep-bjr-root,.rp-badge'))return;
if(root.classList&&root.classList.contains('rp-badged')){checkBadged(root);return;}
if((root.textContent||'').indexOf('[')<0)return;
var w=document.createTreeWalker(root,NodeFilter.SHOW_TEXT,{acceptNode:function(n){
return (n.nodeValue.indexOf('[')>=0&&RE.test(n.nodeValue))?NodeFilter.FILTER_ACCEPT:NodeFilter.FILTER_SKIP;}});
var hits=[];while(w.nextNode())hits.push(w.currentNode);
for(var j=0;j<hits.length;j++){var el2=hits[j].parentElement;if(!el2||el2.childNodes.length!==1||el2.closest('#raceprep-bjr-root,.rp-badge')||el2.classList.contains('rp-badged'))continue;
apply(el2,RE.exec(hits[j].nodeValue));}}
var queue=[],pending=false;
function enqueue(n){if(!n)return;var el=n.nodeType===3?n.parentElement:n.nodeType===1?n:null;
if(!el||el.closest&&el.closest('#raceprep-bjr-root,.rp-badge'))return;
if(el.classList&&el.classList.contains('rp-badged')||(el.textContent||'').indexOf('[')>=0){if(queue.indexOf(el)<0)queue.push(el);}}
new MutationObserver(function(ms){for(var i=0;i<ms.length;i++){var m=ms[i];
if(m.type==='characterData'){var p=m.target.parentElement;if(p&&(p.classList&&p.classList.contains('rp-badged')||(m.target.nodeValue||'').indexOf('[')>=0))enqueue(p);}
else{if(m.target&&m.target.classList&&m.target.classList.contains('rp-badged'))enqueue(m.target);
for(var k=0;k<m.addedNodes.length;k++)enqueue(m.addedNodes[k]);}}
if(!pending&&queue.length){pending=true;setTimeout(function(){pending=false;var batch=queue;queue=[];
try{var done=document.querySelectorAll('.rp-badged');for(var d=0;d<done.length;d++)checkBadged(done[d]);
for(var b=0;b<batch.length;b++)scan(batch[b]);}catch(e){}},250);}}).observe(document.body,{childList:true,subtree:true,characterData:true});
scan(document.body);}catch(e){}})();
]=]
    return cachedJS
end

--- inject (or re-inject after a UI reload) the selector badge script
function M.inject()
    if be and be.executeJS then
        pcall(be.executeJS, be, M.js())
    end
end

return M
