-- GearHead output window: a movable frame with a scrolling, read-only multi-line
-- EditBox, so long output (/gearhead dump) can be selected and copied (Ctrl+C).

local _, ns = ...
local G = _G

local Window = {}
ns.Window = Window

local FRAME_NAME = "GearHeadOutputFrame"

-- Remove color and hyperlink escape codes so copied text is plain.
function Window.plain(text)
	text = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	text = text:gsub("|H.-|h(.-)|h", "%1")
	-- Grammar escapes such as "|4Min:Min;" (singular:plural) -> plural form.
	text = text:gsub("|4[^:;]*:([^;]*);", "%1")
	return text
end

local function create()
	local CreateFrame, UIParent = G.CreateFrame, G.UIParent
	-- BasicFrameTemplateWithInset gives a title bar and close button; fall back to a plain backdrop.
	local ok, f = pcall(CreateFrame, "Frame", FRAME_NAME, UIParent, "BasicFrameTemplateWithInset")
	if not ok or not f then
		f = CreateFrame("Frame", FRAME_NAME, UIParent, "BackdropTemplate")
	end
	f:SetSize(640, 440)
	f:SetPoint("CENTER")
	f:SetFrameStrata("DIALOG")
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", f.StartMoving)
	f:SetScript("OnDragStop", f.StopMovingOrSizing)
	f:SetClampedToScreen(true)

	f.Title = f.TitleText or f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	if not f.TitleText then f.Title:SetPoint("TOP", 0, -6) end

	local scroll = CreateFrame("ScrollFrame", FRAME_NAME .. "Scroll", f, "UIPanelScrollFrameTemplate")
	scroll:SetPoint("TOPLEFT", 14, -32)
	scroll:SetPoint("BOTTOMRIGHT", -32, 42)

	local edit = CreateFrame("EditBox", nil, scroll)
	edit:SetMultiLine(true)
	edit:SetAutoFocus(false)
	edit:SetFontObject(G.ChatFontNormal or "ChatFontNormal")
	edit:SetWidth(580)
	edit:SetScript("OnEscapePressed", function() f:Hide() end)
	-- Read-only: any typing restores the original text.
	edit:SetScript("OnTextChanged", function(self, userInput)
		if userInput then self:SetText(f.text or "") end
	end)
	scroll:SetScrollChild(edit)
	f.Edit = edit

	local select = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	select:SetSize(120, 22)
	select:SetPoint("BOTTOMLEFT", 14, 12)
	select:SetText("Select all")
	select:SetScript("OnClick", function() edit:SetFocus(); edit:HighlightText() end)

	local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	hint:SetPoint("LEFT", select, "RIGHT", 10, 0)
	hint:SetText("Ctrl+C to copy the selection. Esc closes.")

	if not f.CloseButton then
		local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
		close:SetPoint("TOPRIGHT", -2, -2)
	end
	-- Close with Escape like Blizzard panels.
	if type(G.UISpecialFrames) == "table" then table.insert(G.UISpecialFrames, FRAME_NAME) end
	return f
end

-- Show lines in the window. Returns false when no UI is available (caller prints to chat).
function Window.show(title, lines)
	if not (G.CreateFrame and G.UIParent) then return false end
	local ok, err = pcall(function()
		Window.frame = Window.frame or create()
		local f = Window.frame
		f.text = Window.plain(table.concat(lines, "\n"))
		f.Title:SetText(title)
		f.Edit:SetText(f.text)
		f:Show()
		f.Edit:SetFocus()
		f.Edit:HighlightText()
	end)
	if not ok then
		ns.log("window failed: %s", tostring(err))
		return false
	end
	return true
end

return Window
