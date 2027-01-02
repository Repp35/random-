--!strict
-- [[ welcome ]]

function Game.showWelcome(ui)
  local note = ui:Notify({ Title = "Phantom Ball", Content = "Exodus Hub", Stacked = true, Channel = "bubble", Duration = 3 })
  if not note then return end
  Runtime.track({ Disconnect = function() note.Close() end })
end
