-- Minimal pure-Luau signal. Listeners run in their own threads so one failure cannot block others.

local Signal = {}
Signal.__index = Signal

function Signal.new()
	return setmetatable({ _listeners = {} }, Signal)
end

function Signal:Connect(listener: (...any) -> ())
	local key = {}
	self._listeners[key] = listener
	return {
		Disconnect = function()
			self._listeners[key] = nil
		end,
	}
end

function Signal:Fire(...)
	for _, listener in self._listeners do
		task.spawn(listener, ...)
	end
end

return Signal
