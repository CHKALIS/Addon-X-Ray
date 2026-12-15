-- Runs a long job in a coroutine, a few milliseconds per frame, and walks lua/ folders.

local CD = ConflictDetector
local Scanner = {}
CD.Scanner = Scanner

Scanner.FRAME_BUDGET = 0.004 -- seconds of work per frame
Scanner.MAX_DEPTH = 32

local HOOK_ID = "ConflictDetector.ScanStep"

local job      -- coroutine of the running job
local deadline = 0
local frames = 0

function Scanner.IsRunning()
    return job ~= nil
end

function Scanner.GetFramesUsed()
    return frames
end

-- Yields once this frame's budget is spent; does nothing outside the job.
function Scanner.CheckBudget()
    if job ~= nil and coroutine.running() == job and SysTime() > deadline then
        coroutine.yield()
    end
end

-- Waits for the next frame. Outside the job a wait loop would freeze the game.
function Scanner.WaitFrame()
    if job == nil or coroutine.running() ~= job then
        error("ConflictDetector: Scanner.WaitFrame called outside of the scan job", 2)
    end
    coroutine.yield()
end

-- onError receives the stack trace. Returns false if a job is already running.
function Scanner.Start(jobFn, onDone, onError)
    if job ~= nil then
        return false
    end

    local co = coroutine.create(jobFn)
    local lastFrame = -1
    job = co
    frames = 0

    local function finish(callback, value)
        job = nil
        hook.Remove("Think", HOOK_ID)
        hook.Remove("DrawOverlay", HOOK_ID)
        callback(value)
    end

    -- Must return nothing: a hook returning a value blocks the other addons.
    local function step()
        local frame = FrameNumber()
        if frame == lastFrame then return end
        lastFrame = frame

        frames = frames + 1
        deadline = SysTime() + Scanner.FRAME_BUDGET

        local ok, value = coroutine.resume(co)
        if not ok then
            finish(onError, debug.traceback(co, tostring(value)))
        elseif coroutine.status(co) == "dead" then
            finish(onDone, value)
        end
    end

    -- The wiki says Think stops while the game is paused; DrawOverlay does not.
    hook.Add("Think", HOOK_ID, step)
    hook.Add("DrawOverlay", HOOK_ID, step)
    return true
end

-- Calls onFile(path relative to lua/, original casing) for every .lua file.
-- file.Find is not recursive, hence the explicit stack.
function Scanner.WalkSource(source, onFile)
    local stack = { { "", 0 } }

    while #stack > 0 do
        local item = table.remove(stack)
        local dir, depth = item[1], item[2]

        local files, dirs = file.Find(source.luaRoot .. dir .. "*", source.pathId)
        if files ~= nil then
            for _, name in ipairs(files) do
                if string.lower(string.sub(name, -4)) == ".lua" then
                    onFile(dir .. name)
                end
            end

            if depth < Scanner.MAX_DEPTH then
                for _, sub in ipairs(dirs) do
                    stack[#stack + 1] = { dir .. sub .. "/", depth + 1 }
                end
            end
        end

        Scanner.CheckBudget()
    end
end
