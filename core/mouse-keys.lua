-- Key codes keep punctuation and keypad keys independent of the shortcut separator.
local modifiers={
    ctrl={59,"control","deviceLeftControl"}, rightctrl={62,"control","deviceRightControl"},
    alt={58,"alternate","deviceLeftAlternate"}, rightalt={61,"alternate","deviceRightAlternate"},
    shift={56,"shift","deviceLeftShift"}, rightshift={60,"shift","deviceRightShift"},
    cmd={55,"command","deviceLeftCommand"}, rightcmd={54,"command","deviceRightCommand"},
}
local function ordinary(part)
    if part:match("^[a-z0-9]$") or
        ({left=true,right=true,up=true,down=true,space=true,returnKey=true,tab=true,escape=true,delete=true})[part] then
        return part=="returnKey" and "return" or part
    end
    local n=tonumber(part:match("^k(%d+)$"))
    if n and n<=126 and part=="k"..n and (n<54 or n>63) and rawget(hs.keycodes.map,n) then return n end
end
local function parse(action)
    local parts,seen,key={},{},nil
    for name in (action.."+"):gmatch("([^+]*)%+") do
        if key then return end
        local mod=modifiers[name]
        if mod then
            if seen[mod[2]] then return end
            seen[mod[2]]=true
            parts[#parts+1]=name
        else
            key=ordinary(name)
            if not key then return end
        end
    end
    if key or #parts>0 then return parts,key end
end
local function choices()
    local keys={}
    for n=0,126 do
        local name=rawget(hs.keycodes.map,n)
        if name and (n<54 or n>63) then
            local value=name=="return" and "returnKey" or name
            keys[#keys+1]={code=n,name=name,value=ordinary(value) and value or "k"..n}
        end
    end
    return keys
end
local function sender(hs,modifierEvent)
    local event=hs.eventtap.event
    local masks=event.rawFlagMasks
    local held={}
    local function change(name,down)
        local mod=modifiers[name]
        local group,side=masks[mod[2]],masks[mod[3]]
        local raw=modifierEvent()
        local state=held[name]
        if down then
            if state then state.count=state.count+1;return end
            held[name]={count=1,external=raw & side~=0}
            if held[name].external then return end
            raw=raw | group | side
        else
            if not state then return end
            state.count=state.count-1
            if state.count>0 then return end
            held[name]=nil
            if state.external then return end
            raw=raw & ~side & ~group
            for _,other in pairs(modifiers) do
                if other[2]==mod[2] and raw & masks[other[3]]~=0 then raw=raw | group end
            end
        end
        for other,s in pairs(held) do
            local m=modifiers[other]
            if not s.external then raw=raw | masks[m[2]] | masks[m[3]] end
        end
        modifierEvent(mod[1],down,raw)
    end
    return function(action,down)
        local parts,key=parse(action)
        if not parts then return end
        if key then
            local raw=0
            for _,name in ipairs(parts) do
                local m=modifiers[name]
                raw=raw | masks[m[2]] | masks[m[3]]
            end
            for _,press in ipairs({true,false}) do
                local e=event.newKeyEvent({},key,press)
                e:rawFlags(e:rawFlags() | raw):post()
            end
        else
            if down~=false then for _,name in ipairs(parts) do change(name,true) end end
            if down~=true then for i=#parts,1,-1 do change(parts[i],false) end end
        end
    end
end
return {parse=parse,choices=choices,sender=sender}
