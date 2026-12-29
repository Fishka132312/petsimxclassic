if not game:IsLoaded() then game.Loaded:Wait() end

local speaker = game:GetService("Players").LocalPlayer
local getconnections = getconnections or get_signal_cons

if getconnections then
    for _, c in getconnections(speaker.Idled) do
        pcall(function() c:Disable() end)
        pcall(function() c:Disconnect() end)
    end
end

speaker.Idled:Connect(function()
    local VirtualInputManager = Instance.new("VirtualInputManager")
    VirtualInputManager:SendMouseButtonEvent(0, 0, 0, true, game, 0)
    VirtualInputManager:SendMouseButtonEvent(0, 0, 0, false, game, 0)
    VirtualInputManager:Destroy()
end)

pcall(function()
    game:GetService("StarterGui"):SetCore("SendNotification", {Title = "Anti Idle", Text = "Anti idle is enabled"})
end)