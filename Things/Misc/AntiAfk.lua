if not game:IsLoaded() then game.Loaded:Wait() end

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")

local speaker = Players.LocalPlayer
local getconnections = getconnections or get_signal_cons

-- Loaded at GUI start but stays off until _G.AntiAfk.Set(true) is called by the checkbox
local AntiAfk = { Enabled = false, IdleCount = 0 }

local idleConnection
local disabledConnections = {}

local function click()
    return pcall(function()
        local VirtualInputManager = Instance.new("VirtualInputManager")
        VirtualInputManager:SendMouseButtonEvent(0, 0, 0, true, game, 0)
        VirtualInputManager:SendMouseButtonEvent(0, 0, 0, false, game, 0)
        VirtualInputManager:Destroy()
    end)
end

function AntiAfk.Set(value)
    value = value and true or false
    if value == AntiAfk.Enabled then return end
    AntiAfk.Enabled = value

    if value then
        -- Game's own Idled handlers are only disabled (not disconnected) so they can be restored
        if getconnections then
            pcall(function()
                for _, c in getconnections(speaker.Idled) do
                    if pcall(function() c:Disable() end) then
                        table.insert(disabledConnections, c)
                    end
                end
            end)
        end
        idleConnection = speaker.Idled:Connect(function()
            AntiAfk.IdleCount += 1
            click()
        end)
    else
        if idleConnection then
            idleConnection:Disconnect()
            idleConnection = nil
        end
        for _, c in disabledConnections do
            pcall(function() c:Enable() end)
        end
        table.clear(disabledConnections)
    end
end

function AntiAfk.Test()
    local clicked = click()
    local text = string.format("Enabled: %s | click: %s | game handlers off: %d | idle caught: %d",
        tostring(AntiAfk.Enabled), clicked and "OK" or "FAILED", #disabledConnections, AntiAfk.IdleCount)
    pcall(function()
        StarterGui:SetCore("SendNotification", { Title = "Anti AFK test", Text = text, Duration = 8 })
    end)
    return text
end

_G.AntiAfk = AntiAfk
_G.AntiAfkTest = AntiAfk.Test

local Signal = (getgenv and getgenv() or _G).PetsSignal
if Signal then
    Signal.OnClose(function()
        AntiAfk.Set(false)
    end)
end