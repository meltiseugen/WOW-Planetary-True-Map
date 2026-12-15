local _, NS = ...
local theme = _G.TestMapAddonThemeLibrary
NS.JanisTheme = theme:New({ addon = NS.MapAddon,
    assetRoot = NS.MapAddon.assetRoot .. "Libs\\JanisTheme-1.0\\Assets\\" })

function NS.JanisTheme:CreateResizeButton(frame, options)
    frame:SetResizable(true)
    frame:SetResizeBounds(options.minWidth or 700, options.minHeight or 500)
    local button = CreateFrame("Button", nil, frame)
    button:SetSize(20, 20)
    button:SetPoint("BOTTOMRIGHT", -4, 4)
    button:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    button:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    button:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    button:SetScript("OnMouseDown", function(_, mouseButton)
        if mouseButton == "LeftButton" then frame:StartSizing("BOTTOMRIGHT") end
    end)
    button:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        NS.MapAddon:SaveMapWindow()
    end)
    return button
end
