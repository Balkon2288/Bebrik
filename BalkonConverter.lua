if not game:IsLoaded() then game.Loaded:Wait() end
if game.PlaceId ~= 537413528 then
    print("[BALKON] Not Build a Boat, skipped")
    return
end
while not game:GetService("Players").LocalPlayer do task.wait() end
local HttpService = game:GetService("HttpService")
local CoreGui = game:GetService("CoreGui")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")
local LocalPlayer = Players.LocalPlayer
MIN_BLOCK_SIZE = 0.05
EDGE_GAP = 0.35
EDGE_LIFT = 0
MAX_FILL = 24
FRAME_BUDGET = 0.012
WELD_EPS = 0.001
TOL = 1e-4
FACE_LIFT = 0
local connections = {}
function connect(signal, fn)
    local c = signal:Connect(fn)
    table.insert(connections, c)
    return c
end
local lastWait = os.clock()
local currentJob = 0
local activeJob = nil
function breathe()
    if os.clock() - lastWait > (activeJob and 0.2 or FRAME_BUDGET) then
        RunService.Heartbeat:Wait()
        lastWait = os.clock()
    end
    if activeJob and activeJob ~= currentJob then
        error("cancelled", 0)
    end
end
local Solver = { margin = 0.09, fast = false }
do
    local GOOD_ENOUGH = 0.003
    local EPS_AREA = 2e-5
    local SMALL = { { 1.5, 1 }, { 2.5, 2 }, { 4, 3 } }
    local function area(p)
        local s, n = 0, #p
        for i = 1, n do
            local a, b = p[i], p[i % n + 1]
            s += a[1] * b[2] - a[2] * b[1]
        end
        return s / 2
    end
    local function clip(p, nx, ny, c)
        local out, n = {}, #p
        for i = 1, n do
            local a, b = p[i], p[i % n + 1]
            local da, db = nx * a[1] + ny * a[2] - c, nx * b[1] + ny * b[2] - c
            if da <= 0 then out[#out + 1] = a end
            if (da < 0 and db > 0) or (da > 0 and db < 0) then
                local t = da / (da - db)
                out[#out + 1] = { a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t }
            end
        end
        return out
    end
    local function piece(p)
        if #p < 3 then return nil end
        local a = area(p)
        if a < EPS_AREA then return nil end
        local cx, cy = 0, 0
        for _, q in ipairs(p) do cx += q[1] cy += q[2] end
        cx, cy = cx / #p, cy / #p
        local r = 0
        for _, q in ipairs(p) do
            r = math.max(r, math.sqrt((q[1] - cx) ^ 2 + (q[2] - cy) ^ 2))
        end
        return { p = p, area = a, cx = cx, cy = cy, r = r }
    end
    local function build(T, th, a, b)
        a, b = math.clamp(a, 0, 1), math.clamp(b, 0, 1)
        if b <= a then return nil end
        local ux, uy = math.cos(th), math.sin(th)
        local X, Y = {}, {}
        local xmin, xmax = math.huge, -math.huge
        for i = 1, 3 do
            X[i] = T[i][1] * ux + T[i][2] * uy
            Y[i] = T[i][2] * ux - T[i][1] * uy
            xmin, xmax = math.min(xmin, X[i]), math.max(xmax, X[i])
        end
        local x0, x1 = xmin + (xmax - xmin) * a, xmin + (xmax - xmin) * b
        if x1 - x0 < MIN_BLOCK_SIZE then return nil end
        local function section(x)
            local lo, hi = math.huge, -math.huge
            for i = 1, 3 do
                local j = i % 3 + 1
                local dx = X[j] - X[i]
                if math.abs(dx) < 1e-9 then
                    if math.abs(x - X[i]) < 1e-7 then
                        lo, hi = math.min(lo, Y[i], Y[j]), math.max(hi, Y[i], Y[j])
                    end
                else
                    local t = (x - X[i]) / dx
                    if t >= -1e-9 and t <= 1 + 1e-9 then
                        local y = Y[i] + (Y[j] - Y[i]) * t
                        lo, hi = math.min(lo, y), math.max(hi, y)
                    end
                end
            end
            return lo, hi
        end
        local l0, h0 = section(x0)
        local l1, h1 = section(x1)
        local y0, y1 = math.max(l0, l1), math.min(h0, h1)
        if y1 - y0 < MIN_BLOCK_SIZE then return nil end
        local w, d = x1 - x0, y1 - y0
        local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
        return {
            th = th, a = a, b = b, ux = ux, uy = uy,
            x0 = x0, x1 = x1, y0 = y0, y1 = y1, w = w, d = d,
            cx = mx * ux - my * uy, cy = mx * uy + my * ux,
            r = math.sqrt(w * w + d * d) / 2,
        }
    end
    local function near(q, r)
        local dx, dy, s = q.cx - r.cx, q.cy - r.cy, q.r + r.r
        return dx * dx + dy * dy < s * s
    end
    local function gain(holes, r)
        local ux, uy, total = r.ux, r.uy, 0
        for _, q in ipairs(holes) do
            if near(q, r) then
                local p = clip(q.p, -ux, -uy, -r.x0)
                if #p >= 3 then p = clip(p, ux, uy, r.x1) end
                if #p >= 3 then p = clip(p, uy, -ux, -r.y0) end
                if #p >= 3 then p = clip(p, -uy, ux, r.y1) end
                if #p >= 3 then total += area(p) end
            end
        end
        return total
    end
    local function subtract(holes, r)
        local out = {}
        local ux, uy = r.ux, r.uy
        local planes = {
            { -ux, -uy, -r.x0 }, { ux, uy, r.x1 },
            { uy, -ux, -r.y0 }, { -uy, ux, r.y1 },
        }
        for _, q in ipairs(holes) do
            if not near(q, r) then
                out[#out + 1] = q
            else
                local rest = q.p
                for _, h in ipairs(planes) do
                    if #rest < 3 then break end
                    local outside = piece(clip(rest, -h[1], -h[2], -h[3]))
                    if outside then out[#out + 1] = outside end
                    rest = clip(rest, h[1], h[2], h[3])
                end
            end
        end
        return out
    end
    local function total(holes)
        local s, big = 0, 0
        for _, q in ipairs(holes) do
            s += q.area
            big = math.max(big, q.area)
        end
        return s, big
    end
    local function refine(T, holes, r, score)
        local sa, sx = 0.12, 0.12
        while sx > 0.007 do
            local improved = false
            for _, m in ipairs({
                { 0, sx, 0 }, { 0, -sx, 0 }, { 0, 0, sx }, { 0, 0, -sx },
                { 0, sx, sx }, { 0, -sx, -sx }, { sa, 0, 0 }, { -sa, 0, 0 },
            }) do
                local c = build(T, r.th + m[1], r.a + m[2], r.b + m[3])
                if c then
                    local s = gain(holes, c)
                    if s > score + 1e-7 then
                        r, score, improved = c, s, true
                    end
                end
            end
            if not improved then sa /= 2 sx /= 2 end
        end
        return r, score
    end
    local CUTS = { 0, 0.18, 0.45, 0.75, 1 }
    local function place(T, holes, angles)
        local first, second, s1, s2 = nil, nil, 0, 0
        for _, th in ipairs(angles) do
            for i = 1, #CUTS - 1 do
                for j = i + 1, #CUTS do
                    local c = build(T, th, CUTS[i], CUTS[j])
                    if c then
                        local s = gain(holes, c)
                        if s > s1 then
                            second, s2, first, s1 = first, s1, c, s
                        elseif s > s2 then
                            second, s2 = c, s
                        end
                    end
                end
            end
        end
        local sorted = table.clone(holes)
        table.sort(sorted, function(p, q) return p.area > q.area end)
        for h = 1, math.min(2, #sorted) do
            for _, th in ipairs(angles) do
                local ux, uy = math.cos(th), math.sin(th)
                local lo, hi = math.huge, -math.huge
                for i = 1, 3 do
                    local x = T[i][1] * ux + T[i][2] * uy
                    lo, hi = math.min(lo, x), math.max(hi, x)
                end
                local x0, x1 = math.huge, -math.huge
                for _, p in ipairs(sorted[h].p) do
                    local x = p[1] * ux + p[2] * uy
                    x0, x1 = math.min(x0, x), math.max(x1, x)
                end
                local c = build(T, th, (x0 - lo) / (hi - lo), (x1 - lo) / (hi - lo))
                if c then
                    local s = gain(holes, c)
                    if s > s1 then
                        second, s2, first, s1 = first, s1, c, s
                    elseif s > s2 then
                        second, s2 = c, s
                    end
                end
            end
        end
        if not first then return nil, 0 end
        first, s1 = refine(T, holes, first, s1)
        return first, s1
    end
    local function analyze(T)
        local side, ang = {}, {}
        for i = 1, 3 do
            local p, q = T[i], T[i % 3 + 1]
            local dx, dy = q[1] - p[1], q[2] - p[2]
            side[i] = math.sqrt(dx * dx + dy * dy)
            ang[i] = math.atan2(dy, dx)
        end
        local S = area(T)
        local info = { area = S, height = 2 * S / side[1], side = side }
        local biggest = math.deg(math.acos(math.clamp(
            (side[2] ^ 2 + side[3] ^ 2 - side[1] ^ 2) / (2 * side[2] * side[3]), -1, 1)))
        info.aspect = side[1] / info.height
        if info.aspect > 4 then
            info.kind = "needle"
        elseif biggest > 100 then
            info.kind = "obtuse"
        elseif biggest >= 80 then
            info.kind = "right"
        else
            info.kind = "acute"
        end
        local bis = {}
        for i = 1, 3 do
            local v, p, q = T[i], T[i % 3 + 1], T[(i + 1) % 3 + 1]
            local a = math.atan2(p[2] - v[2], p[1] - v[1])
            local b = math.atan2(q[2] - v[2], q[1] - v[1])
            bis[i] = math.atan2(math.sin(a) + math.sin(b), math.cos(a) + math.cos(b))
        end
        local q = math.pi / 2
        if info.kind == "needle" then
            info.angles = { ang[1], ang[2], ang[3], bis[1], bis[2] }
            info.starts = { ang[1], ang[2], ang[3] }
        elseif info.kind == "right" then
            info.angles = { ang[2], ang[2] + q, ang[1], bis[1], bis[2], bis[3] }
            info.starts = { ang[2], ang[1], bis[3] }
        elseif info.kind == "obtuse" then
            info.angles = { ang[1], ang[2], ang[3], bis[1], bis[2], bis[3] }
            info.starts = { ang[1], ang[2], ang[3] }
        else
            info.angles = { ang[1], ang[2], ang[3], bis[1] + q, bis[2] + q, bis[3] + q }
            info.starts = { ang[1], ang[2], ang[3] }
        end
        return info
    end
    local function inset(T, info, m)
        local a, b, c = info.side[2], info.side[3], info.side[1]
        local per = a + b + c
        local r = 2 * info.area / per
        if m >= r - 1e-4 then return nil end
        local ix = (T[1][1] * a + T[2][1] * b + T[3][1] * c) / per
        local iy = (T[1][2] * a + T[2][2] * b + T[3][2] * c) / per
        local k = 1 - m / r
        local out = {}
        for i = 1, 3 do
            out[i] = { ix + (T[i][1] - ix) * k, iy + (T[i][2] - iy) * k }
        end
        return out
    end
    local function holesAfter(start, rects, skip)
        local holes = start
        for i, r in ipairs(rects) do
            if i ~= skip then holes = subtract(holes, r) end
        end
        return holes
    end
    local function solve(T, N)
        local info = analyze(T)
        local size = 2 * info.area / (info.side[1] + info.side[2] + info.side[3]) / (Solver.margin / 0.45)
        local cap = nil
        for _, step in ipairs(SMALL) do
            if size <= step[1] then cap = step[2] break end
        end
        local minCount = cap or 4
        local limit = cap or math.max(N, 4)
        local target = { piece(inset(T, info, Solver.margin) or T) }
        if #target == 0 then return {} end
        local goal = math.min(target[1].area * GOOD_ENOUGH, 0.03)
        local useful = math.min(target[1].area * 0.0002, 0.004)
        local best, bestScore
        for _, th in ipairs({ info.starts[1], info.starts[2] }) do
            local rects, holes = {}, target
            for k = 1, math.min(2, limit) do
                local r, s = place(T, holes, k == 1 and { th } or info.angles)
                if not r or s < EPS_AREA then break end
                table.insert(rects, r)
                holes = subtract(holes, r)
                breathe()
            end
            local left, big = total(holes)
            local score = left + 0.5 * big
            if not bestScore or score < bestScore then best, bestScore = rects, score end
        end
        local rects = best
        local holes = holesAfter(target, rects)
        while #rects < limit and total(holes) > goal do
            local r, s = place(T, holes, info.angles)
            if not r or s < useful then break end
            table.insert(rects, r)
            holes = subtract(holes, r)
            breathe()
        end
        for _ = 1, 1 do
            local changed = false
            for i = 1, #rects do
                local others = holesAfter(target, rects, i)
                local old = gain(others, rects[i])
                local r, s = place(T, others, info.angles)
                local moved, ms = refine(T, others, rects[i], old)
                if ms > s then r, s = moved, ms end
                if r and s > old + target[1].area * 0.0005 then
                    rects[i], changed = r, true
                end
                breathe()
            end
            if not changed then break end
        end
        if #rects < minCount then
            local full = holesAfter({ piece(T) }, rects)
            while #rects < minCount do
                local r, s = place(T, full, info.angles)
                if not r or s < EPS_AREA then break end
                table.insert(rects, r)
                full = subtract(full, r)
            end
        end
        return rects
    end
    local function width(q)
        local p, best = q.p, math.huge
        for i = 1, #p do
            local a, b = p[i], p[i % #p + 1]
            local dx, dy = b[1] - a[1], b[2] - a[2]
            local l = math.sqrt(dx * dx + dy * dy)
            if l > 1e-6 then
                local far = 0
                for _, v in ipairs(p) do
                    far = math.max(far, math.abs((v[1] - a[1]) * dy - (v[2] - a[2]) * dx) / l)
                end
                best = math.min(best, far)
            end
        end
        return best
    end
    local function makeRect(th, x0, x1, y0, y1)
        local ux, uy = math.cos(th), math.sin(th)
        local w, d = x1 - x0, y1 - y0
        local mx, my = (x0 + x1) / 2, (y0 + y1) / 2
        return {
            th = th, ux = ux, uy = uy, x0 = x0, x1 = x1, y0 = y0, y1 = y1, w = w, d = d,
            cx = mx * ux - my * uy, cy = mx * uy + my * ux, r = math.sqrt(w * w + d * d) / 2,
        }
    end
    local function inside(T, th, x0, x1, y0, y1)
        local ux, uy = math.cos(th), math.sin(th)
        for i = 1, 3 do
            local a, b = T[i], T[i % 3 + 1]
            local dx, dy = b[1] - a[1], b[2] - a[2]
            local limit = -1e-6 * math.sqrt(dx * dx + dy * dy)
            for _, x in ipairs({ x0, x1 }) do
                for _, y in ipairs({ y0, y1 }) do
                    local px, py = x * ux - y * uy, x * uy + y * ux
                    if dx * (py - a[2]) - dy * (px - a[1]) < limit then return false end
                end
            end
        end
        return true
    end
    local function grow(T, th, box)
        for side = 1, 4 do
            local sign = (side == 1 or side == 3) and -1 or 1
            local low, high = 0, math.abs(T[2][1]) + math.abs(T[3][1]) + math.abs(T[3][2])
            for _ = 1, 14 do
                local mid = (low + high) / 2
                local try = { box[1], box[2], box[3], box[4] }
                try[side] += sign * mid
                if inside(T, th, try[1], try[2], try[3], try[4]) then low = mid else high = mid end
            end
            box[side] += sign * low
        end
        return makeRect(th, box[1], box[2], box[3], box[4])
    end
    local GAP = 0.004
    local function seal(T, info, rects)
        local inner = inset(T, info, Solver.margin)
        if not inner then return rects end
        local target = { piece(inner) }
        if #target == 0 then return rects end
        for i, r in ipairs(rects) do
            if not r.x0 then
                local mx, my = r.cx * r.ux + r.cy * r.uy, r.cy * r.ux - r.cx * r.uy
                rects[i] = makeRect(math.atan2(r.uy, r.ux), mx - r.w / 2, mx + r.w / 2, my - r.d / 2, my + r.d / 2)
            end
        end
        local holes = holesAfter(target, rects)
        local guard = 0
        while #holes > 0 and guard < 600 do
            guard += 1
            local big = 1
            for i = 2, #holes do
                if holes[i].area > holes[big].area then big = i end
            end
            local q = holes[big]
            if width(q) < GAP then
                table.remove(holes, big)
            else
                local angles = table.clone(info.angles)
                for i = 1, #q.p do
                    local a, b = q.p[i], q.p[i % #q.p + 1]
                    table.insert(angles, math.atan2(b[2] - a[2], b[1] - a[1]))
                end
                local best, bestGain, bestBox, bestAngle = nil, 0, nil, nil
                for _, th in ipairs(angles) do
                    local ux, uy = math.cos(th), math.sin(th)
                    local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
                    for _, v in ipairs(q.p) do
                        local x, y = v[1] * ux + v[2] * uy, v[2] * ux - v[1] * uy
                        x0, x1 = math.min(x0, x), math.max(x1, x)
                        y0, y1 = math.min(y0, y), math.max(y1, y)
                    end
                    local pad = math.max(0, MIN_BLOCK_SIZE - (x1 - x0)) / 2
                    x0, x1 = x0 - pad, x1 + pad
                    pad = math.max(0, MIN_BLOCK_SIZE - (y1 - y0)) / 2
                    y0, y1 = y0 - pad, y1 + pad
                    if inside(T, th, x0, x1, y0, y1) then
                        local r = makeRect(th, x0, x1, y0, y1)
                        local g = gain(holes, r)
                        if g > bestGain then best, bestGain, bestBox, bestAngle = r, g, { x0, x1, y0, y1 }, th end
                    end
                end
                if best then
                    best = grow(T, bestAngle, bestBox)
                    table.insert(rects, best)
                    holes = subtract(holes, best)
                else
                    local far, nx, ny, a0 = 0, 1, 0, q.p[1]
                    for _, a in ipairs(q.p) do
                        for _, b in ipairs(q.p) do
                            local l = (a[1] - b[1]) ^ 2 + (a[2] - b[2]) ^ 2
                            if l > far then far, nx, ny, a0 = l, b[1] - a[1], b[2] - a[2], a end
                        end
                    end
                    local c = nx * (a0[1] + nx / 2) + ny * (a0[2] + ny / 2)
                    table.remove(holes, big)
                    local left, right = piece(clip(q.p, nx, ny, c)), piece(clip(q.p, -nx, -ny, -c))
                    if left then table.insert(holes, left) end
                    if right then table.insert(holes, right) end
                end
                breathe()
            end
        end
        for i = #rects, 1, -1 do
            local open = false
            for _, q in ipairs(holesAfter(target, rects, i)) do
                if width(q) >= GAP then open = true break end
            end
            if not open and #rects > 1 then table.remove(rects, i) end
        end
        return rects
    end
    local function single(T)
        local info = analyze(T)
        local r = 2 * info.area / (info.side[1] + info.side[2] + info.side[3])
        local size = r / (Solver.margin / 0.45)
        if size > 4 then return nil end
        local inner = inset(T, info, Solver.margin)
        local target = { piece(inner or T) }
        if #target == 0 then return {} end
        local best = place(T, target, info.angles)
        if not best then return nil end
        best = grow(T, best.th, { best.x0, best.x1, best.y0, best.y1 })
        for _, q in ipairs(subtract(target, best)) do
            if width(q) >= GAP then return nil end
        end
        return { best }
    end
    local cache = {}
    local FAST = { { 1, 0.5 }, { 2, 0.5 }, { 3, 0.5 }, { 1, 0.22 }, { 2, 0.22 }, { 3, 0.22 } }
    local function fastSolve(T, N)
        local out = {}
        for index = 1, math.min(N, #FAST) do
            local side, t = FAST[index][1], FAST[index][2]
            local A, B, C = T[side], T[side % 3 + 1], T[(side + 1) % 3 + 1]
            local dx, dy = B[1] - A[1], B[2] - A[2]
            local L = math.sqrt(dx * dx + dy * dy)
            local ux, uy = dx / L, dy / L
            local px = (C[1] - A[1]) * ux + (C[2] - A[2]) * uy
            local h = (C[2] - A[2]) * ux - (C[1] - A[1]) * uy
            local x0, x1 = math.max(0, t * px), math.min(L, L - t * (L - px))
            local w, d = x1 - x0, t * math.abs(h)
            if w >= MIN_BLOCK_SIZE and d >= MIN_BLOCK_SIZE then
                local mx, my = (x0 + x1) / 2, (h >= 0 and d or -d) / 2
                table.insert(out, {
                    ux = ux, uy = uy, w = w, d = d,
                    cx = A[1] + ux * mx - uy * my, cy = A[2] + uy * mx + ux * my,
                })
            end
        end
        return out
    end
    function Solver.fill(a, b, c, N)
        local ab, bc, ca = (b - a).Magnitude, (c - b).Magnitude, (a - c).Magnitude
        if bc > ab and bc >= ca then
            a, b, c = b, c, a
        elseif ca > ab and ca > bc then
            a, b, c = c, a, b
        end
        local L = (b - a).Magnitude
        if L < MIN_BLOCK_SIZE then return {} end
        local U = (b - a) / L
        local px = (c - a):Dot(U)
        local side = (c - a) - U * px
        local h = side.Magnitude
        if h < MIN_BLOCK_SIZE then return {} end
        local V = side / h
        local key = string.format("%d_%.3f_%.3f_%.3f_%.3f", N, L, px, h, Solver.margin)
        local rects
        if Solver.fast then key = "F" .. key end
        rects = cache[key]
        if not rects then
            local T = { { 0, 0 }, { L, 0 }, { px, h } }
            rects = single(T)
        end
        if not rects then
            local T = { { 0, 0 }, { L, 0 }, { px, h } }
            rects = seal(T, analyze(T), Solver.fast and fastSolve(T, N) or solve(T, N))
            cache[key] = rects
        end
        local out = {}
        for _, r in ipairs(rects) do
            table.insert(out, {
                center = a + U * r.cx + V * r.cy,
                x = U * r.ux + V * r.uy,
                y = V * r.ux - U * r.uy,
                w = r.w,
                d = r.d,
            })
        end
        return out
    end
end
MERGE_FLAT = true
local Geo = {}
do
    local function weld(vertices)
        local cells, remap = {}, {}
        for i, v in ipairs(vertices) do
            local x = math.floor(v.X / WELD_EPS)
            local y = math.floor(v.Y / WELD_EPS)
            local z = math.floor(v.Z / WELD_EPS)
            local found = nil
            for dx = -1, 1 do
                for dy = -1, 1 do
                    for dz = -1, 1 do
                        local list = cells[(x + dx) .. "," .. (y + dy) .. "," .. (z + dz)]
                        if list and not found then
                            for _, j in ipairs(list) do
                                if (vertices[j] - v).Magnitude <= WELD_EPS then found = j break end
                            end
                        end
                    end
                end
            end
            if not found then
                found = i
                local key = x .. "," .. y .. "," .. z
                cells[key] = cells[key] or {}
                table.insert(cells[key], i)
            end
            remap[i] = found
            if i % 200 == 0 then breathe() end
        end
        return remap
    end
    local function edgeKey(i, j)
        if i < j then return i .. "_" .. j end
        return j .. "_" .. i
    end
    local function asRect(vertices, list)
        local n = list[1].n
        local points, area = {}, 0
        for _, t in ipairs(list) do
            local a, b, c = vertices[t[1]], vertices[t[2]], vertices[t[3]]
            area += (b - a):Cross(c - a).Magnitude / 2
            table.insert(points, a)
            table.insert(points, b)
            table.insert(points, c)
        end
        local origin = points[1]
        local tried = {}
        for _, t in ipairs(list) do
            for k = 1, 3 do
                local e = vertices[t[k % 3 + 1]] - vertices[t[k]]
                local u = (e - n * e:Dot(n)).Unit
                local v = n:Cross(u)
                local key = string.format("%.3f_%.3f_%.3f", u.X, u.Y, u.Z)
                if not tried[key] then
                    tried[key] = true
                    local x0, x1, y0, y1 = 0, 0, 0, 0
                    for _, p in ipairs(points) do
                        local x, y = (p - origin):Dot(u), (p - origin):Dot(v)
                        x0, x1 = math.min(x0, x), math.max(x1, x)
                        y0, y1 = math.min(y0, y), math.max(y1, y)
                    end
                    local box = (x1 - x0) * (y1 - y0)
                    if math.abs(box - area) <= box * 0.002 and x1 - x0 >= MIN_BLOCK_SIZE and y1 - y0 >= MIN_BLOCK_SIZE then
                        local o = origin + u * x0 + v * y0
                        local w, h = x1 - x0, y1 - y0
                        return {
                            n = n, x = u, y = v, w = w, h = h, plane = list[1].plane, plane = list[1].plane,
                            center = o + u * (w / 2) + v * (h / 2),
                            corners = { o, o + u * w, o + u * w + v * h, o + v * h },
                        }
                    end
                end
            end
        end
        return nil
    end
    local function mergeFlat(vertices, tris)
        local byEdge = {}
        for _, t in ipairs(tris) do
            for k = 1, 3 do
                local key = edgeKey(t[k], t[k % 3 + 1])
                byEdge[key] = byEdge[key] or {}
                table.insert(byEdge[key], t)
            end
        end
        local function neighbours(t, seed)
            local out = {}
            local p0 = vertices[seed[1]]
            for k = 1, 3 do
                for _, o in ipairs(byEdge[edgeKey(t[k], t[k % 3 + 1])]) do
                    local flat = o ~= t and o.n:Dot(seed.n) > 0.99995
                    for i = 1, 3 do
                        if flat and math.abs((vertices[o[i]] - p0):Dot(seed.n)) > 0.005 then flat = false end
                    end
                    if flat then table.insert(out, o) end
                end
            end
            return out
        end
        local rects, rest, seen = {}, {}, {}
        local counter = 0
        for _, seed in ipairs(tris) do
            if not seen[seed] then
                seen[seed] = true
                local region, head = { seed }, 1
                while head <= #region do
                    for _, o in ipairs(neighbours(region[head], seed)) do
                        if not seen[o] then
                            seen[o] = true
                            table.insert(region, o)
                        end
                    end
                    head += 1
                    counter += 1
                    if counter % 50 == 0 then breathe() end
                end
                local whole = asRect(vertices, region)
                if whole then
                    table.insert(rects, whole)
                else
                    local inRegion, used = {}, {}
                    for _, t in ipairs(region) do inRegion[t] = true end
                    for _, t in ipairs(region) do
                        if not used[t] then
                            for _, o in ipairs(neighbours(t, seed)) do
                                if inRegion[o] and not used[o] then
                                    local pair = asRect(vertices, { t, o })
                                    if pair then
                                        used[t], used[o] = true, true
                                        table.insert(rects, pair)
                                        break
                                    end
                                end
                            end
                            if not used[t] then
                                used[t] = true
                                table.insert(rest, t)
                            end
                        end
                    end
                end
            end
        end
        local merged = true
        while merged do
            merged = false
            local i = 1
            while i <= #rects do
                local a = rects[i]
                for j = #rects, i + 1, -1 do
                    local b = rects[j]
                    if a.n:Dot(b.n) > 0.99995 and math.abs((b.center - a.center):Dot(a.n)) <= 0.005
                        and (b.center - a.center).Magnitude <= (a.w + a.h + b.w + b.h) / 2 then
                        local x0, x1, y0, y1 = math.huge, -math.huge, math.huge, -math.huge
                        for _, list in ipairs({ a.corners, b.corners }) do
                            for _, p in ipairs(list) do
                                local x, y = (p - a.center):Dot(a.x), (p - a.center):Dot(a.y)
                                x0, x1 = math.min(x0, x), math.max(x1, x)
                                y0, y1 = math.min(y0, y), math.max(y1, y)
                            end
                        end
                        local w, h = x1 - x0, y1 - y0
                        if math.abs(w * h - a.w * a.h - b.w * b.h) <= w * h * 0.001 then
                            local o = a.center + a.x * x0 + a.y * y0
                            a = {
                                n = a.n, x = a.x, y = a.y, w = w, h = h, plane = a.plane,
                                center = o + a.x * (w / 2) + a.y * (h / 2),
                                corners = { o, o + a.x * w, o + a.x * w + a.y * h, o + a.y * h },
                            }
                            rects[i] = a
                            table.remove(rects, j)
                            merged = true
                        end
                    end
                end
                i += 1
                breathe()
            end
        end
        return rects, rest
    end
    local function triangulate(vertices, ids)
        local out, list = {}, table.clone(ids)
        if #list > 3 then
            local normal = Vector3.zero
            for k = 1, #list do
                normal += vertices[list[k]]:Cross(vertices[list[k % #list + 1]])
            end
            local function turn(a, b, p)
                return (b - a):Cross(p - a):Dot(normal)
            end
            local guard = 0
            while #list > 3 and guard < 2000 do
                guard += 1
                local found = false
                for i = 1, #list do
                    local i1, i2, i3 = list[(i - 2) % #list + 1], list[i], list[i % #list + 1]
                    local a, b, c = vertices[i1], vertices[i2], vertices[i3]
                    local ear = turn(a, b, c) > 1e-9
                    if ear then
                        for _, j in ipairs(list) do
                            local p = vertices[j]
                            if j ~= i1 and j ~= i2 and j ~= i3 and turn(a, b, p) > 0 and turn(b, c, p) > 0 and turn(c, a, p) > 0 then
                                ear = false
                                break
                            end
                        end
                    end
                    if ear then
                        table.insert(out, { i1, i2, i3 })
                        table.remove(list, i)
                        found = true
                        break
                    end
                end
                if not found then break end
            end
        end
        for j = 2, #list - 1 do
            table.insert(out, { list[1], list[j], list[j + 1] })
        end
        return out
    end
    function Geo.solid(vertices, faces, thick, budget, records, newGroup, noFill)
        local remap = weld(vertices)
        local tris = {}
        local skipped = 0
        for faceIndex, face in ipairs(faces) do
            local ids = {}
            for _, i in ipairs(face) do table.insert(ids, remap[i]) end
            for _, triangle in ipairs(triangulate(vertices, ids)) do
                local i1, i2, i3 = triangle[1], triangle[2], triangle[3]
                local a, b, c = vertices[i1], vertices[i2], vertices[i3]
                local cr = (b - a):Cross(c - a)
                if cr.Magnitude > 1e-8 then
                    table.insert(tris, { i1, i2, i3, n = cr.Unit, plane = Geo.planes[faceIndex] })
                else
                    skipped += 1
                end
            end
        end
        local rects, rest = {}, tris
        if MERGE_FLAT and not Geo.split and not noFill then rects, rest = mergeFlat(vertices, tris) end
        local points, outline, outlinePlanes, triIds = table.clone(vertices), {}, {}, {}
        for _, t in ipairs(rest) do
            table.insert(outline, { t[1], t[2], t[3] })
            outlinePlanes[#outline] = t.plane
            t.tri = Geo.newTri()
            triIds[#outline] = t.tri
        end
        local reach = Geo.edges(points, outline, thick, records, newGroup, outlinePlanes, true, triIds)
        local counter = 0
        local th = math.max(MIN_BLOCK_SIZE, thick)
        Solver.margin = th * 0.45
        for _, rect in ipairs(rects) do
            table.insert(records, {
                cf = CFrame.fromMatrix(rect.center - rect.n * (th / 2 - FACE_LIFT), rect.x, rect.y, rect.n),
                size = Vector3.new(rect.w, rect.h, th),
                group = newGroup(),
                plane = rect.plane,
            })
        end
        local firstSide = {}
        for _, t in ipairs(rest) do
            local group = nil
            for k = 1, 3 do
                local i, j = t[k], t[k % 3 + 1]
                local a, b = vertices[i], vertices[j]
                local length = (b - a).Magnitude
                if length >= MIN_BLOCK_SIZE then
                    local dir = (b - a) / length
                    local inward = t.n:Cross(dir).Unit
                    local key = edgeKey(i, j)
                    local first = firstSide[key]
                    local need = false
                    local c = vertices[t[(k + 1) % 3 + 1]]
                    local function setback(v, other, width)
                        local e1, e2 = other - v, c - v
                        local sin = e1:Cross(e2).Magnitude
                        if sin < 1e-9 then return 0 end
                        local vi = v == a and i or j
                        if reach[key] and reach[key][vi] then return 0 end
                        return math.min(width * math.max(EDGE_GAP, e1:Dot(e2) / sin), length * 0.4)
                    end
                    local function trimmed(width)
                        local t1, t2 = setback(a, b, width), setback(b, a, width)
                        return math.max(MIN_BLOCK_SIZE, length - t1 - t2), dir * ((t1 - t2) / 2)
                    end
                    if not first then
                        firstSide[key] = { n = t.n, m = inward }
                    else
                        local cosT = first.m:Dot(inward)
                        local bend = inward - first.m * cosT
                        need = bend.Magnitude > 0.02 or cosT > 0
                        if cosT > 0.02 and bend.Magnitude > 0.02 and bend:Dot(first.n) <= 0 then
                            local fn = first.n
                            local back = first.m
                            local d1 = back:Cross(fn).Unit
                            group = group or newGroup()
                            local len, shift = trimmed(th)
                            table.insert(records, {
                                cf = CFrame.fromMatrix((a + b) / 2 + shift + back * (th / 2) - fn * (th / 2), d1, fn:Cross(d1), fn),
                                size = Vector3.new(len, th, th),
                                group = group,
                                plane = t.plane,
                                tri = t.tri,
                            })
                        end
                    end
                    if need then
                        local height = (b - a):Cross(vertices[t[(k + 1) % 3 + 1]] - a).Magnitude / length
                        local width = math.max(MIN_BLOCK_SIZE, math.min(th, height))
                        group = group or newGroup()
                        local len, shift = trimmed(width)
                        table.insert(records, {
                            cf = CFrame.fromMatrix((a + b) / 2 + shift + inward * (width / 2) - t.n * (th / 2 - EDGE_LIFT), dir, inward, t.n),
                            size = Vector3.new(len, width, th),
                            group = group,
                            plane = t.plane,
                            tri = t.tri,
                        })
                    end
                end
            end
        end
        for index, t in ipairs(noFill and {} or rest) do
            if Geo.onProgress then Geo.onProgress(index, #rest) end
            breathe()
            local a, b, c = vertices[t[1]], vertices[t[2]], vertices[t[3]]
            local fill = Solver.fill(a, b, c, budget)
            local group = newGroup()
            local n = t.n
            for _, r in ipairs(fill) do
                local x = (r.x - n * r.x:Dot(n)).Unit
                local y = n:Cross(x).Unit
                table.insert(records, {
                    cf = CFrame.fromMatrix(r.center - n * (th / 2 - FACE_LIFT), x, y, n),
                    size = Vector3.new(r.w, r.d, th),
                    group = group,
                    plane = t.plane,
                    tri = t.tri,
                })
            end
            counter += 1
            if counter % 50 == 0 then breathe() end
        end
        return skipped
    end
    local function cornerAngle(prev, at, nxt)
        local a, b = prev - at, nxt - at
        if a.Magnitude < 1e-9 or b.Magnitude < 1e-9 then return math.pi / 2 end
        return math.acos(math.clamp(a.Unit:Dot(b.Unit), -1, 1))
    end
    function Geo.edges(vertices, faces, thick, records, newGroup, planes, fromSolid, triIds)
        planes = planes or Geo.planes
        local remap = weld(vertices)
        local edges, order = {}, {}
        local counter = 0
        for faceIndex, face in ipairs(faces) do
            local ids = {}
            for _, i in ipairs(face) do
                if ids[#ids] ~= remap[i] then table.insert(ids, remap[i]) end
            end
            if #ids > 1 and ids[1] == ids[#ids] then table.remove(ids) end
            local count = #ids
            if count >= 3 then
                local normal = Vector3.zero
                for k = 1, count do
                    normal += vertices[ids[k]]:Cross(vertices[ids[k % count + 1]])
                end
                if normal.Magnitude > 1e-9 then
                    normal = normal.Unit
                    local angles = {}
                    for k = 1, count do
                        angles[k] = cornerAngle(vertices[ids[(k - 2) % count + 1]], vertices[ids[k]], vertices[ids[k % count + 1]])
                    end
                    for k = 1, count do
                        local nk = k % count + 1
                        local i, j = ids[k], ids[nk]
                        local key = edgeKey(i, j)
                        if not edges[key] then
                            edges[key] = { i = math.min(i, j), j = math.max(i, j), faces = {} }
                            table.insert(order, edges[key])
                        end
                        local dir = (vertices[j] - vertices[i]).Unit
                        table.insert(edges[key].faces, {
                            tri = triIds and triIds[faceIndex] or nil,
                            mate = {
                                [i] = edgeKey(ids[(k - 2) % count + 1], i),
                                [j] = edgeKey(j, ids[nk % count + 1]),
                            },
                            plane = planes[faceIndex],
                            angles = { [i] = angles[k], [j] = angles[nk] },
                            n = normal,
                            m = normal:Cross(dir).Unit,
                            weight = (angles[k] + angles[nk]) / 2,
                        })
                    end
                end
            end
            counter += 1
            if counter % 50 == 0 then breathe() end
        end
        local reach, sorted = {}, {}
        for index, edge in ipairs(order) do
            sorted[index] = { edge = edge, index = index, len = (vertices[edge.j] - vertices[edge.i]).Magnitude }
        end
        table.sort(sorted, function(p, q)
            if math.abs(p.len - q.len) > 1e-6 then return p.len > q.len end
            return p.index < q.index
        end)
        for _, item in ipairs(sorted) do
            local edge = item.edge
            local key = edgeKey(edge.i, edge.j)
            reach[key] = {}
            for _, v in ipairs({ edge.i, edge.j }) do
                local free = true
                for _, f in ipairs(edge.faces) do
                    local angle = f.angles[v]
                    local mate = reach[f.mate[v]]
                    if angle and angle < math.pi / 2 - 1e-3 and mate and mate[v] then free = false end
                end
                reach[key][v] = free
            end
        end
        local half = thick / 2
        for _, edge in ipairs(order) do
            local p1, p2 = vertices[edge.i], vertices[edge.j]
            local length = (p2 - p1).Magnitude
            if length >= MIN_BLOCK_SIZE then
                local dir = (p2 - p1) / length
                local f1, f2 = edge.faces[1], edge.faces[2]
                local weighted = Vector3.zero
                for _, f in ipairs(edge.faces) do weighted += f.n * f.weight end
                if weighted.Magnitude < 1e-6 then weighted = f1.n end
                weighted = (weighted - dir * weighted:Dot(dir)).Unit
                local X, Y, alpha = f1.m, -weighted, half
                if #edge.faces == 1 then
                    Y = -f1.n
                elseif #edge.faces == 2 then
                    local cosT = math.clamp(f1.m:Dot(f2.m), -1, 1)
                    local rest = f2.m - f1.m * cosT
                    if rest.Magnitude > 0.02 then
                        Y = rest.Unit
                        if Y:Dot(f1.n) > 0 then
                            Y = -f1.n
                        else
                            local sinT = math.sqrt(1 - cosT * cosT)
                            alpha = half * (sinT + math.abs(cosT) + cosT) / sinT
                            alpha = math.min(alpha, thick * 4)
                        end
                    elseif cosT < 0 then
                        alpha = 0
                    end
                end
                X = (X - Y * X:Dot(Y)).Unit
                local reached = reach[edgeKey(edge.i, edge.j)]
                local function setback(v)
                    if reached[v] then return 0 end
                    local far = thick * EDGE_GAP
                    for _, f in ipairs(edge.faces) do
                        local angle = f.angles[v]
                        if angle and angle > 1e-3 and angle < math.pi / 2 then
                            far = math.max(far, (math.abs(alpha) + half) / math.tan(angle))
                        end
                    end
                    return far
                end
                local t1, t2, width = setback(edge.i), setback(edge.j), thick
                if t1 + t2 > length * 0.8 then
                    local k = length * 0.8 / (t1 + t2)
                    t1, t2, width, alpha = t1 * k, t2 * k, math.max(MIN_BLOCK_SIZE, thick * k), alpha * k
                end
                local size = math.max(MIN_BLOCK_SIZE, length - t1 - t2)
                local center = (p1 + p2) / 2 + dir * ((t1 - t2) / 2) + X * alpha + Y * half
                local side = dir:Cross(Y).Unit
                if fromSolid then center -= Y * EDGE_LIFT end
                table.insert(records, {
                    cf = CFrame.fromMatrix(center, side, Y, side:Cross(Y)),
                    size = Vector3.new(width, thick, size),
                    group = newGroup(),
                    plane = f1.plane,
                    tri = f1.tri or (not fromSolid and Geo.newTri()) or nil,
                })
            end
            counter += 1
            if counter % 50 == 0 then breathe() end
        end
        return reach
    end
    function Geo.findPlanes(vertices, faces, newPlane)
        local remap = weld(vertices)
        local parent, normals, byEdge = {}, {}, {}
        local function find(i)
            while parent[i] ~= i do
                parent[i] = parent[parent[i]]
                i = parent[i]
            end
            return i
        end
        for fi, face in ipairs(faces) do
            parent[fi] = fi
            local normal = Vector3.zero
            for k = 1, #face do
                normal += vertices[face[k]]:Cross(vertices[face[k % #face + 1]])
            end
            normals[fi] = normal.Magnitude > 1e-9 and normal.Unit or Vector3.zero
            for k = 1, #face do
                local key = edgeKey(remap[face[k]], remap[face[k % #face + 1]])
                local list = byEdge[key]
                if not list then
                    byEdge[key] = { fi }
                else
                    for _, other in ipairs(list) do
                        if normals[fi]:Dot(normals[other]) > 0.999 then parent[find(fi)] = find(other) end
                    end
                    table.insert(list, fi)
                end
            end
            if fi % 50 == 0 then breathe() end
        end
        local ids, result = {}, {}
        for fi = 1, #faces do
            local root = find(fi)
            ids[root] = ids[root] or newPlane()
            result[fi] = ids[root]
        end
        return result
    end
    function Geo.wire(vertices, faces, thick, records, newGroup, seen)
        local remap = weld(vertices)
        local counter = 0
        for faceIndex, face in ipairs(faces) do
            for k = 1, #face do
                local i, j = remap[face[k]], remap[face[k % #face + 1]]
                local key = edgeKey(i, j)
                local a, b = vertices[i], vertices[j]
                if not seen[key] and (b - a).Magnitude >= MIN_BLOCK_SIZE then
                    seen[key] = true
                    table.insert(records, {
                        cf = CFrame.lookAt((a + b) / 2, b),
                        size = Vector3.new(thick, thick, (b - a).Magnitude),
                        group = newGroup(),
                        plane = Geo.planes[faceIndex],
                    })
                end
            end
            counter += 1
            if counter % 50 == 0 then breathe() end
        end
    end
    function Geo.face(vertices, faces, thick, records, newGroup)
        local counter = 0
        for faceIndex, face in ipairs(faces) do
            local group = newGroup()
            for j = 2, #face - 1 do
                local p = { vertices[face[1]], vertices[face[j]], vertices[face[j + 1]] }
                local best = nil
                for i = 1, 3 do
                    local p1, p2, p3 = p[i], p[i % 3 + 1], p[(i + 1) % 3 + 1]
                    local e = p2 - p1
                    local cr = e:Cross(p3 - p1)
                    if e.Magnitude > 1e-4 and cr.Magnitude > 1e-6 then
                        local X, Z = e.Unit, cr.Unit
                        local Y = Z:Cross(X)
                        local x3 = (p3 - p1):Dot(X)
                        local x0, x1 = math.min(0, x3), math.max(e.Magnitude, x3)
                        local h = (p3 - p1):Dot(Y)
                        local area = (x1 - x0) * h
                        if not best or area < best.area then
                            best = {
                                area = area,
                                cf = CFrame.fromMatrix(p1 + X * ((x0 + x1) / 2) + Y * (h / 2), X, Y, Z),
                                size = Vector3.new(math.max(MIN_BLOCK_SIZE, x1 - x0), math.max(MIN_BLOCK_SIZE, h), thick),
                            }
                        end
                    end
                end
                if best then
                    table.insert(records, { cf = best.cf, size = best.size, group = group, plane = Geo.planes[faceIndex], tri = Geo.newTri() })
                end
            end
            counter += 1
            if counter % 50 == 0 then breathe() end
        end
    end
end
if CoreGui:FindFirstChild("BABFT_ObjUltra") then
    CoreGui.BABFT_ObjUltra:Destroy()
end
local Neon = {
    bg = Color3.fromRGB(10, 10, 18),
    panel = Color3.fromRGB(17, 18, 31),
    panel2 = Color3.fromRGB(24, 25, 44),
    dark = Color3.fromRGB(14, 15, 26),
    input = Color3.fromRGB(25, 26, 43),
    purple = Color3.fromRGB(130, 75, 255),
    blue = Color3.fromRGB(45, 130, 255),
    green = Color3.fromRGB(40, 220, 145),
    white = Color3.fromRGB(235, 235, 250),
    muted = Color3.fromRGB(135, 140, 165),
    stroke = Color3.fromRGB(65, 60, 105),
    soft = Color3.fromRGB(65, 90, 155),
    deep = Color3.fromRGB(45, 65, 115),
    violet = Color3.fromRGB(95, 60, 140),
    ok = Color3.fromRGB(35, 105, 75),
    danger = Color3.fromRGB(105, 38, 65),
    track = Color3.fromRGB(40, 42, 65),
}
function new(class, props, parent)
    local o = Instance.new(class)
    for k, v in pairs(props) do o[k] = v end
    o.Parent = parent
    return o
end
function corner(o, r)
    new("UICorner", { CornerRadius = UDim.new(0, r or 8) }, o)
end
function outline(o)
    new("UIStroke", { Color = Neon.stroke, Transparency = 0.25, Thickness = 1 }, o)
end
function frame(parent, pos, size, color)
    local f = new("Frame", { Position = pos, Size = size, BackgroundColor3 = color or Neon.panel, BorderSizePixel = 0 }, parent)
    corner(f, 6)
    outline(f)
    return f
end
function label(parent, text, pos, size, textSize, color)
    return new("TextLabel", {
        BackgroundTransparency = 1, Position = pos, Size = size, Text = text,
        TextColor3 = color or Neon.white, Font = Enum.Font.GothamBold, TextSize = textSize or 9,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, parent)
end
function button(parent, text, pos, size, color, onClick)
    local b = new("TextButton", {
        Text = text, Position = pos, Size = size, BackgroundColor3 = color or Neon.panel2,
        TextColor3 = Neon.white, Font = Enum.Font.GothamBold, TextSize = 8, BorderSizePixel = 0,
    }, parent)
    corner(b, 6)
    local press = new("UIScale", {}, b)
    local function zoom(v)
        if Neon.anim == false then v = 1 end
        TweenService:Create(press, TweenInfo.new(0.1), { Scale = v }):Play()
    end
    b.MouseButton1Down:Connect(function() zoom(0.92) end)
    b.MouseButton1Up:Connect(function() zoom(1) end)
    b.MouseEnter:Connect(function() zoom(1.03) end)
    b.MouseLeave:Connect(function() zoom(1) end)
    if onClick then b.MouseButton1Click:Connect(onClick) end
    return b
end
function input(parent, pos, size, default, placeholder)
    local t = new("TextBox", {
        Position = pos, Size = size, Text = default, PlaceholderText = placeholder,
        BackgroundColor3 = Neon.input, TextColor3 = Neon.white, PlaceholderColor3 = Neon.muted,
        Font = Enum.Font.Gotham, TextSize = 8, BorderSizePixel = 0, ClearTextOnFocus = false,
    }, parent)
    corner(t, 6)
    return t
end
function scroller(parent, pos, size)
    local s = new("ScrollingFrame", {
        Position = pos, Size = size, BackgroundColor3 = Neon.dark, BorderSizePixel = 0,
        ScrollBarThickness = 3, CanvasSize = UDim2.new(0, 0, 0, 0),
    }, parent)
    local layout = new("UIListLayout", { Padding = UDim.new(0, 2), SortOrder = Enum.SortOrder.LayoutOrder }, s)
    layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(function()
        s.CanvasSize = UDim2.new(0, 0, 0, layout.AbsoluteContentSize.Y + 4)
    end)
    return s
end
function isPointer(i)
    return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end
function slider(parent, text, y, minValue, maxValue, initial, onChange)
    label(parent, text, UDim2.fromOffset(8, y), UDim2.fromOffset(50, 16), 8)
    local left = 24
    if #text > 1 then left = 60 end
    local track = frame(parent, UDim2.fromOffset(left, y + 5), UDim2.new(1, -(left + 36), 0, 6), Neon.track)
    local fill = frame(track, UDim2.fromOffset(0, 0), UDim2.new(0, 0, 1, 0), Neon.purple)
    local handle = button(track, "", UDim2.fromOffset(0, 0), UDim2.fromOffset(12, 12), Neon.white)
    local valueLabel = label(parent, "", UDim2.new(1, -32, 0, y), UDim2.fromOffset(26, 16), 8)
    valueLabel.TextXAlignment = Enum.TextXAlignment.Right
    local value, dragging = initial, false
    local function set(v)
        value = math.clamp(math.floor(v + 0.5), minValue, maxValue)
        local rel = (value - minValue) / (maxValue - minValue)
        fill.Size = UDim2.new(rel, 0, 1, 0)
        handle.Position = UDim2.new(rel, -6, 0.5, -6)
        valueLabel.Text = tostring(value)
    end
    local function fromX(x)
        local rel = math.clamp((x - track.AbsolutePosition.X) / math.max(track.AbsoluteSize.X, 1), 0, 1)
        set(minValue + rel * (maxValue - minValue))
        onChange(value)
    end
    local function began(i)
        if isPointer(i) then dragging = true fromX(i.Position.X) end
    end
    handle.InputBegan:Connect(began)
    track.InputBegan:Connect(began)
    connect(UserInputService.InputChanged, function(i)
        if dragging and (i.UserInputType == Enum.UserInputType.MouseMovement or i.UserInputType == Enum.UserInputType.Touch) then
            fromX(i.Position.X)
        end
    end)
    connect(UserInputService.InputEnded, function(i)
        if isPointer(i) then dragging = false end
    end)
    set(initial)
    return { set = set, get = function() return value end }
end
local Mode = "Solid"
local ColorMode = "Static"
local Color1 = Color3.fromRGB(34, 111, 37)
local Color2 = Color3.fromRGB(186, 197, 207)
local materials = {
    "PlasticBlock", "GlassBlock", "MetalBlock", "WoodBlock", "NeonBlock", "FabricBlock",
    "GraniteBlock", "MarbleBlock", "SlateBlock", "BrickBlock", "CobblestoneBlock",
    "GrassBlock", "IceBlock", "SandBlock", "ConcreteBlock", "CorrodedMetalBlock", "PebbleBlock",
}
local defaultMaterial = "MetalBlock"
local selectedFile = nil
local Look = { alpha = 0, stops = nil, dir = "Y" }
local model = nil
local previewFolder = nil
local respawn
local previewOrigin = Vector3.zero
local previewOffset = Vector3.zero
local previewRotation = CFrame.identity
local selected = {}
local ScreenGui = new("ScreenGui", { Name = "BABFT_ObjUltra", DisplayOrder = 999, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, CoreGui)
local Main = frame(ScreenGui, UDim2.fromScale(0.5, 0.5), UDim2.fromOffset(760, 520), Neon.bg)
Main.AnchorPoint = Vector2.new(0.5, 0.5)
Main.Active = true
Main.Draggable = true
local uiScale = new("UIScale", {}, Main)
local Header = frame(Main, UDim2.fromOffset(8, 8), UDim2.new(1, -16, 0, 40))
label(Header, "♛", UDim2.fromOffset(10, 0), UDim2.fromOffset(28, 40), 18, Neon.purple)
label(Header, "BALKON CONVERTER ++", UDim2.fromOffset(38, 3), UDim2.fromOffset(280, 18), 12)
label(Header, "Build a Boat for Treasure • OBJ Import System", UDim2.fromOffset(39, 21), UDim2.fromOffset(300, 12), 7, Neon.muted)
local StatsFrame = new("Frame", { Position = UDim2.fromOffset(8, 54), Size = UDim2.new(1, -16, 0, 34), BackgroundTransparency = 1 }, Main)
function stat(x, title, accent)
    local f = frame(StatsFrame, UDim2.new(x, 0, 0, 0), UDim2.new(1/4, -5, 1, 0))
    label(f, title, UDim2.fromOffset(7, 2), UDim2.new(1, -14, 0, 10), 7, Neon.muted)
    return label(f, "0", UDim2.fromOffset(7, 13), UDim2.new(1, -14, 0, 17), 11, accent)
end
local StatBlocks = stat(0, "BLOCK COUNT", Neon.blue)
local StatObjects = stat(1/4, "OBJECTS", Neon.purple)
local StatPolygons = stat(2/4, "POLYGONS", Neon.green)
local StatTriangles = stat(3/4, "TRIANGLES", Neon.green)
local Left = new("ScrollingFrame", {
    Position = UDim2.fromOffset(8, 94), Size = UDim2.fromOffset(245, 418), BackgroundColor3 = Neon.panel,
    BorderSizePixel = 0, ScrollBarThickness = 3, CanvasSize = UDim2.fromOffset(0, 646),
}, Main)
corner(Left, 8)
local Right = frame(Main, UDim2.fromOffset(259, 94), UDim2.new(1, -267, 0, 418))
local Build = frame(Right, UDim2.fromOffset(8, 166), UDim2.new(1, -16, 0, 88))
label(Build, "7. BUILD", UDim2.fromOffset(8, 4), UDim2.fromOffset(80, 12))
local Status = label(Build, "Ready", UDim2.fromOffset(10, 18), UDim2.new(1, -20, 0, 14), 8, Neon.green)
local ProgressBG = frame(Build, UDim2.fromOffset(10, 34), UDim2.new(1, -20, 0, 3), Neon.track)
local ProgressBar = frame(ProgressBG, UDim2.fromOffset(0, 0), UDim2.new(0, 0, 1, 0), Neon.purple)
function progress(x)
    ProgressBar.Size = UDim2.new(math.clamp(x, 0, 1), 0, 1, 0)
end
function updateStats()
    local blocks, objects = 0, 0
    if model then
        objects = #model.objects
        for _, object in ipairs(model.objects) do
            if not object.hidden then blocks += #object.records end
        end
    end
    StatBlocks.Text = tostring(blocks)
    StatObjects.Text = tostring(objects)
    StatPolygons.Text = tostring(model and model.polygons or 0)
    StatTriangles.Text = tostring(model and model.triangles or 0)
end
function alphaFor(record)
    return (record.owner and record.owner.transparency or Look.alpha) / 100
end
function gradientAt(alpha)
    local stops = Look.stops
    if not stops then return Color1:Lerp(Color2, alpha) end
    local x = alpha * (#stops - 1)
    local i = math.min(math.floor(x) + 1, #stops - 1)
    return stops[i]:Lerp(stops[i + 1], x - (i - 1))
end
Look.undo, Look.redo = {}, {}
function Look.snapshot()
    local state = { model = model, offset = previewOffset, rotation = previewRotation, objects = {} }
    for i, object in ipairs(model.objects) do
        state.objects[i] = { object = object, color = object.color, transparency = object.transparency,
            hidden = object.hidden, material = object.material }
    end
    return state
end
function Look.push()
    if not model then return end
    table.insert(Look.undo, Look.snapshot())
    if #Look.undo > 50 then table.remove(Look.undo, 1) end
    table.clear(Look.redo)
end
function colorFor(record)
    if record.owner and record.owner.color then return record.owner.color end
    if ColorMode == "Rainbow" then
        if record.tri then return Color3.fromHSV((record.tri * 0.618034) % 1, 0.8, 1) end
        return model.groupColors[record.group]
    elseif ColorMode == "Multi" then
        return Color3.fromHSV((record.index * 0.618034) % 1, 0.75, 1)
    elseif ColorMode == "Gradient" then
        local alpha = 0.5
        local pos = record.cf.Position
        if Look.dir == "RADIAL" then
            local radius = (model.high - model.low).Magnitude / 2
            if radius > 1e-4 then alpha = math.clamp((pos - model.pivot).Magnitude / radius, 0, 1) end
        else
            local range = model.high[Look.dir] - model.low[Look.dir]
            if range > 1e-4 then alpha = math.clamp((pos[Look.dir] - model.low[Look.dir]) / range, 0, 1) end
        end
        return gradientAt(alpha)
    end
    return Color1
end
function worldCF(record)
    local shift = previewOrigin + previewOffset
    return CFrame.new(shift + model.pivot) * previewRotation * CFrame.new(-model.pivot) * record.cf
end
local recoloring, recolorAgain = false, false
function recolor()
    if recoloring then recolorAgain = true return end
    if not model or not previewFolder then return end
    recoloring = true
    task.spawn(function()
        repeat
            recolorAgain = false
            local target = model
            local started = os.clock()
            for _, object in ipairs(target.objects) do
                for i, part in ipairs(object.parts) do
                    if model ~= target then break end
                    if part and part.Parent then
                        part.Color = colorFor(object.records[i])
                        part.Transparency = alphaFor(object.records[i])
                    end
                    if os.clock() - started > FRAME_BUDGET then
                        RunService.Heartbeat:Wait()
                        started = os.clock()
                    end
                end
            end
        until not recolorAgain
        recoloring = false
    end)
end
local FileMenu, MaterialMenu
function heading(text, y)
    label(Left, text, UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 15))
end
function menuItem(menu, text, onClick)
    local b = button(menu, text, UDim2.fromOffset(0, 0), UDim2.new(1, -4, 0, 18), Neon.panel2, onClick)
    b.ZIndex = 1001
    return b
end
function clearMenu(menu)
    for _, c in ipairs(menu:GetChildren()) do
        if c:IsA("TextButton") then c:Destroy() end
    end
end
heading("1. IMPORT", 4)
local FileBtn
FileBtn = button(Left, "SELECT OBJ FILE", UDim2.fromOffset(8, 21), UDim2.new(1, -16, 0, 22), Neon.purple, function()
    MaterialMenu.Visible = false
    FileMenu.Visible = not FileMenu.Visible
    if not FileMenu.Visible then return end
    clearMenu(FileMenu)
    if not listfiles or not isfile then menuItem(FileMenu, "File browsing unavailable") return end
    local ok, files = pcall(listfiles, "")
    if not ok or type(files) ~= "table" then menuItem(FileMenu, "Cannot read files") return end
    table.sort(files)
    local found = 0
    for _, path in ipairs(files) do
        if type(path) == "string" and path:lower():match("%.obj$") and isfile(path) then
            found += 1
            local name = path:match("[^/\\]+$") or path
            menuItem(FileMenu, name, function()
                selectedFile = path
                FileBtn.Text = name
                FileMenu.Visible = false
            end)
        end
    end
    if found == 0 then menuItem(FileMenu, "No OBJ files found") end
end)
heading("2. FORMAT", 48)
local modeButtons = {}
function refreshModes()
    for key, b in pairs(modeButtons) do
        b.BackgroundColor3 = key == Mode and Neon.purple or Neon.panel2
    end
end
for i, key in ipairs({ "Wire", "Face", "Solid", "Edges" }) do
    modeButtons[key] = button(Left, key:upper(), UDim2.new((i - 1) * 0.25, 6, 0, 65), UDim2.new(0.25, -8, 0, 20), nil, function()
        Mode = key
        refreshModes()
    end)
end
refreshModes()
local ScaleInput = input(Left, UDim2.fromOffset(8, 89), UDim2.new(0.5, -11, 0, 18), "1", "Scale")
local ThickInput = input(Left, UDim2.new(0.5, 3, 0, 89), UDim2.new(0.5, -11, 0, 18), "0.2", "Thick")
heading("3. MATERIAL", 130)
local MaterialBtn
MaterialBtn = button(Left, "MATERIAL: " .. defaultMaterial, UDim2.fromOffset(8, 147), UDim2.new(1, -16, 0, 20), nil, function()
    FileMenu.Visible = false
    MaterialMenu.Visible = not MaterialMenu.Visible
    if not MaterialMenu.Visible then return end
    clearMenu(MaterialMenu)
    for _, material in ipairs(materials) do
        menuItem(MaterialMenu, material, function()
            Look.push()
            defaultMaterial = material
            MaterialBtn.Text = "MATERIAL: " .. material
            if model then
                for _, object in ipairs(model.objects) do object.material = material end
            end
            MaterialMenu.Visible = false
            respawn()
        end)
    end
end)
heading("4. COLOR MODE", 171)
local colorButtons = {}
local sliders1, sliders2 = {}, {}
local previewGradient, colorInfo
function refreshColorUI()
    for key, b in pairs(colorButtons) do
        b.BackgroundColor3 = key == ColorMode and Neon.purple or Neon.panel2
    end
    local second = ColorMode == "Gradient" and Color2 or Color1
    if ColorMode == "Gradient" and Look.stops then
        local points = {}
        for i, c in ipairs(Look.stops) do
            points[i] = ColorSequenceKeypoint.new((i - 1) / (#Look.stops - 1), c)
        end
        previewGradient.Color = ColorSequence.new(points)
    else
        previewGradient.Color = ColorSequence.new(Color1, second)
    end
    local r, g, b = math.floor(Color1.R * 255 + 0.5), math.floor(Color1.G * 255 + 0.5), math.floor(Color1.B * 255 + 0.5)
    colorInfo.Text = string.format("Current: RGB(%d,%d,%d) %s", r, g, b,
        string.format("#%02X%02X%02X", r, g, b))
    recolor()
end
function setColors(c1, c2)
    Color1, Color2 = c1, c2
    sliders1[1].set(c1.R * 255) sliders1[2].set(c1.G * 255) sliders1[3].set(c1.B * 255)
    sliders2[1].set(c2.R * 255) sliders2[2].set(c2.G * 255) sliders2[3].set(c2.B * 255)
end
for i, key in ipairs({ "Static", "Gradient", "Random", "Rainbow", "Multi" }) do
    colorButtons[key] = button(Left, key, UDim2.new((i - 1) * 0.2, 4, 0, 187), UDim2.new(0.2, -6, 0, 20), nil, function()
        ColorMode = key
        if key == "Random" then
            Look.stops = nil
            setColors(Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)),
                Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)))
        end
        refreshColorUI()
    end)
end
function colorPanel(title, y, initial, list, apply)
    local panel = frame(Left, UDim2.fromOffset(8, y), UDim2.new(1, -16, 0, 66), Neon.dark)
    label(panel, title, UDim2.fromOffset(6, 3), UDim2.fromOffset(120, 12), 7, Neon.muted)
    local values = { initial.R * 255, initial.G * 255, initial.B * 255 }
    for i, name in ipairs({ "R", "G", "B" }) do
        list[i] = slider(panel, name, 16 + (i - 1) * 17, 0, 255, values[i], function()
            apply(Color3.fromRGB(list[1].get(), list[2].get(), list[3].get()))
            Look.stops = nil
            refreshColorUI()
        end)
    end
end
colorPanel("COLOR 1 (START)", 211, Color1, sliders1, function(c) Color1 = c end)
colorPanel("COLOR 2 (END)", 281, Color2, sliders2, function(c) Color2 = c end)
local bar = frame(Left, UDim2.fromOffset(8, 353), UDim2.new(1, -16, 0, 9), Color3.new(1, 1, 1))
previewGradient = new("UIGradient", {}, bar)
colorInfo = label(Left, "", UDim2.fromOffset(8, 366), UDim2.new(1, -16, 0, 14), 7, Neon.muted)
local presets = frame(Left, UDim2.fromOffset(8, 384), UDim2.new(1, -16, 0, 58), Neon.dark)
label(presets, "PRESETS", UDim2.fromOffset(6, 2), UDim2.fromOffset(80, 12), 7, Neon.muted)
local presetColors = {
    { Color3.fromRGB(255, 0, 0), Color3.fromRGB(0, 0, 255) },
    { Color3.fromRGB(0, 255, 0), Color3.fromRGB(255, 255, 0) },
    { Color3.fromRGB(255, 165, 0), Color3.fromRGB(128, 0, 128) },
    { Color3.fromRGB(0, 255, 255), Color3.fromRGB(255, 0, 255) },
    { Color3.fromRGB(0, 0, 0), Color3.fromRGB(255, 255, 255) },
    { Color3.fromRGB(255, 255, 255), Color3.fromRGB(0, 0, 0) },
    { Color3.fromRGB(34, 111, 37), Color3.fromRGB(186, 197, 207) },
    { Color3.fromRGB(255, 69, 0), Color3.fromRGB(75, 0, 130) },
}
for i, pair in ipairs(presetColors) do
    local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
    local b = button(presets, "", UDim2.fromOffset(6 + col * 54, 16 + row * 20), UDim2.fromOffset(48, 17), Color3.new(1, 1, 1), function()
        ColorMode = "Gradient"
        Look.stops = nil
        setColors(pair[1], pair[2])
        refreshColorUI()
    end)
    new("UIGradient", { Color = ColorSequence.new(pair[1], pair[2]) }, b)
end
do
    local panel = frame(Left, UDim2.fromOffset(8, 448), UDim2.new(1, -16, 0, 24), Neon.dark)
    slider(panel, "ALPHA %", 4, 0, 100, 0, function(v)
        Look.alpha = v
        recolor()
    end)
    local multi = frame(Left, UDim2.fromOffset(8, 476), UDim2.new(1, -16, 0, 58), Neon.dark)
    label(multi, "MULTI GRADIENTS", UDim2.fromOffset(6, 2), UDim2.fromOffset(120, 12), 7, Neon.muted)
    local rgb = Color3.fromRGB
    local list = {
        { rgb(255, 0, 0), rgb(255, 165, 0), rgb(255, 255, 0), rgb(0, 200, 0), rgb(0, 120, 255), rgb(150, 0, 255) },
        { rgb(40, 0, 0), rgb(200, 20, 0), rgb(255, 140, 0), rgb(255, 240, 120) },
        { rgb(0, 10, 60), rgb(0, 90, 180), rgb(0, 200, 210), rgb(220, 255, 250) },
        { rgb(40, 20, 90), rgb(150, 40, 140), rgb(255, 90, 90), rgb(255, 200, 90) },
        { rgb(50, 30, 15), rgb(30, 110, 40), rgb(120, 190, 70), rgb(240, 240, 240) },
        { rgb(0, 20, 40), rgb(0, 255, 150), rgb(60, 160, 255), rgb(170, 70, 255) },
        { rgb(255, 120, 180), rgb(255, 240, 250), rgb(110, 210, 255) },
        { rgb(20, 20, 25), rgb(110, 115, 130), rgb(240, 240, 250), rgb(90, 95, 110) },
    }
    for i, stops in ipairs(list) do
        local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
        local b = button(multi, "", UDim2.fromOffset(6 + col * 54, 16 + row * 20), UDim2.fromOffset(48, 17), Color3.new(1, 1, 1), function()
            ColorMode = "Gradient"
            setColors(stops[1], stops[#stops])
            Look.stops = stops
            refreshColorUI()
        end)
        local points = {}
        for k, c in ipairs(stops) do
            points[k] = ColorSequenceKeypoint.new((k - 1) / (#stops - 1), c)
        end
        new("UIGradient", { Color = ColorSequence.new(points) }, b)
    end
end
do
    local names = { Y = "BOTTOM → TOP (Y)", X = "LEFT → RIGHT (X)", Z = "FRONT → BACK (Z)", RADIAL = "CENTER → OUT" }
    local nextDir = { Y = "X", X = "Z", Z = "RADIAL", RADIAL = "Y" }
    local b
    b = button(Left, "DIRECTION: " .. names[Look.dir], UDim2.fromOffset(8, 538), UDim2.new(1, -16, 0, 22), nil, function()
        Look.dir = nextDir[Look.dir]
        b.Text = "DIRECTION: " .. names[Look.dir]
        recolor()
    end)
end
do
    local panel = frame(Left, UDim2.fromOffset(8, 564), UDim2.new(1, -16, 0, 78), Neon.dark)
    local function field(text, x, y, default, hint)
        label(panel, text, UDim2.fromOffset(x, y), UDim2.fromOffset(34, 18), 7, Neon.muted)
        return input(panel, UDim2.fromOffset(x + 34, y), UDim2.fromOffset(38, 18), default, hint)
    end
    Look.detailBox = field("DETAIL%", 6, 4, "100", "%")
    Look.limitBox = field("LIMIT", 82, 4, "", "off")
    Look.sx = field("SIZE X", 6, 28, "1", "X")
    Look.sy = field("Y", 82, 28, "1", "Y")
    Look.sz = field("Z", 158, 28, "1", "Z")
    for i, axis in ipairs({ "x", "y", "z" }) do
        local b
        b = button(panel, "MIRROR " .. axis:upper(), UDim2.fromOffset(6 + (i - 1) * 74, 54), UDim2.fromOffset(68, 18), nil, function()
            Look["m" .. axis] = not Look["m" .. axis]
            b.BackgroundColor3 = Look["m" .. axis] and Neon.purple or Neon.panel2
            Status.Text = "Press PREVIEW to apply"
        end)
    end
end
FileMenu = scroller(Left, UDim2.fromOffset(8, 45), UDim2.new(1, -16, 0, 100))
FileMenu.Visible, FileMenu.ZIndex = false, 1000
MaterialMenu = scroller(Left, UDim2.fromOffset(8, 209), UDim2.new(1, -16, 0, 110))
MaterialMenu.Visible, MaterialMenu.ZIndex = false, 1000
do
    local RAW = "https://raw.githubusercontent.com/"
    local catalog = {}
    for _, name in ipairs({ "cow", "suzanne", "alligator", "teapot", "stanford-bunny", "fandisk", "beetle",
        "beetle-alt", "homer", "cheburashka", "woody", "spot", "rocker-arm" }) do
        table.insert(catalog, { name = name, url = RAW .. "alecjacobson/common-3d-test-models/HEAD/data/" .. name .. ".obj" })
    end
    for _, path in ipairs({ "tree.obj", "male02/male02.obj", "female02/female02.obj", "walt/WaltHead.obj" }) do
        table.insert(catalog, { name = path:match("([^/]+)%.obj$"), url = RAW .. "mrdoob/three.js/HEAD/examples/models/obj/" .. path })
    end
    local panel = frame(Left, UDim2.fromOffset(8, 45), UDim2.new(1, -16, 0, 220), Neon.dark)
    panel.Visible, panel.ZIndex = false, 1100
    local query = input(panel, UDim2.fromOffset(4, 4), UDim2.new(1, -52, 0, 20), "", "name / owner/repo / URL")
    local results = scroller(panel, UDim2.fromOffset(4, 28), UDim2.new(1, -8, 1, -32))
    local function choose(path)
        selectedFile = path
        FileBtn.Text = path
        panel.Visible = false
    end
    local function download(name, url)
        if not writefile then Status.Text = "File functions unavailable!" return end
        Status.Text = "Downloading " .. name .. "..."
        task.spawn(function()
            local ok, data = pcall(function() return game:HttpGet(url) end)
            if not ok or type(data) ~= "string" or not ("\n" .. data):find("\nv ") then
                Status.Text = "Download failed or not an OBJ file"
                return
            end
            local file = name:gsub("[^%w%-_]", "_") .. ".obj"
            writefile(file, data)
            choose(file)
            Status.Text = "Downloaded: " .. file
        end)
    end
    local function search()
        clearMenu(results)
        local text = query.Text:gsub("^%s+", ""):gsub("%s+$", "")
        if text:match("^https?://") then
            download(text:match("([^/?]+)%.obj") or "model", text)
            return
        end
        local repo = text:match("^[%w%-_%.]+/[%w%-_%.]+$")
        if repo then
            menuItem(results, "Searching " .. repo .. "...")
            task.spawn(function()
                local ok, data = pcall(function()
                    return HttpService:JSONDecode(game:HttpGet("https://api.github.com/repos/" .. repo .. "/git/trees/HEAD?recursive=1"))
                end)
                clearMenu(results)
                if not ok or not data.tree then
                    menuItem(results, "Repo not found or GitHub limit, try later")
                    return
                end
                local found = 0
                for _, item in ipairs(data.tree) do
                    if item.path:lower():match("%.obj$") and (item.size or 0) < 3000000 and found < 60 then
                        found += 1
                        local name = item.path:match("([^/]+)%.[^.]+$")
                        local encoded = item.path:gsub(" ", "%%20")
                        menuItem(results, string.format("%s (%d KB)", name, item.size // 1024), function()
                            download(name, RAW .. repo .. "/HEAD/" .. encoded)
                        end)
                    end
                end
                if found == 0 then menuItem(results, "No OBJ files in this repo") end
            end)
            return
        end
        local lower, found = text:lower(), 0
        if listfiles then
            local ok, files = pcall(listfiles, "")
            for _, path in ipairs(ok and files or {}) do
                local name = path:match("[^/\\]+$") or path
                if name:lower():match("%.obj$") and name:lower():find(lower, 1, true) then
                    found += 1
                    menuItem(results, "[FILE] " .. name, function() choose(path) end)
                end
            end
        end
        for _, item in ipairs(catalog) do
            if item.name:lower():find(lower, 1, true) then
                found += 1
                menuItem(results, "[WEB] " .. item.name, function() download(item.name, item.url) end)
            end
        end
        if found == 0 then menuItem(results, "Nothing found") end
    end
    query.FocusLost:Connect(search)
    FileBtn.Size = UDim2.new(0.68, -10, 0, 22)
    button(Left, "SEARCH", UDim2.new(0.68, 2, 0, 21), UDim2.new(0.32, -10, 0, 22), Neon.blue, function()
        FileMenu.Visible, MaterialMenu.Visible = false, false
        panel.Visible = not panel.Visible
        if panel.Visible then search() end
    end)
end
refreshColorUI()
label(Right, "6. OBJECT EDITOR", UDim2.fromOffset(8, 4), UDim2.new(1, -16, 0, 14))
label(Right, "Select OBJ sections and assign their block material", UDim2.fromOffset(8, 19), UDim2.new(1, -16, 0, 11), 7, Neon.muted)
local Editor = frame(Right, UDim2.fromOffset(8, 34), UDim2.new(1, -16, 0, 126), Neon.panel2)
local ObjectList = scroller(Editor, UDim2.fromOffset(5, 5), UDim2.new(0.5, -8, 1, -32))
local refreshObjects
function showObjects(only)
    if not model or not previewFolder then Status.Text = "Create preview first" return end
    for _, object in ipairs(model.objects) do
        if not only then object.hidden = nil end
        if object.folder then
            object.folder.Parent = (not object.hidden and (not only or only[object])) and previewFolder or nil
        end
    end
    Status.Text = only and "Showing selected objects" or "All parts restored"
    if not only then refreshObjects() updateStats() end
end
local highlights = {}
refreshObjects = function()
    for _, h in ipairs(highlights) do h:Destroy() end
    table.clear(highlights)
    Look.outline = (Look.outline or 0) + 1
    local mine, parts = Look.outline, {}
    for object in pairs(selected) do
        for _, part in ipairs(object.parts) do
            if #parts >= 6000 then break end
            table.insert(parts, part)
        end
    end
    task.spawn(function()
        for i, part in ipairs(parts) do
            if mine ~= Look.outline then return end
            table.insert(highlights, new("SelectionBox", { Adornee = part, LineThickness = 0.01,
                Color3 = Color3.fromRGB(0, 180, 0), SurfaceColor3 = Color3.fromRGB(75, 255, 75),
                SurfaceTransparency = 0.7 }, CoreGui))
            if i % 250 == 0 then task.wait() end
        end
    end)
    for _, c in ipairs(ObjectList:GetChildren()) do
        if c:IsA("Frame") then c:Destroy() end
    end
    if not model then return end
    for index, object in ipairs(model.objects) do
        local row = new("Frame", { Size = UDim2.new(1, -4, 0, 19), BackgroundTransparency = 1, LayoutOrder = index }, ObjectList)
        local mark = (selected[object] and "[✓] " or "[ ] ") .. (object.hidden and "(hidden) " or "")
        button(row, mark .. "[" .. #object.records .. "] " .. object.name, UDim2.fromOffset(0, 0), UDim2.new(1, -38, 1, 0), nil, function()
            selected[object] = not selected[object] or nil
            refreshObjects()
        end).TextTruncate = Enum.TextTruncate.AtEnd
        button(row, "ONLY", UDim2.new(1, -36, 0, 0), UDim2.new(0, 36, 1, 0), Neon.soft, function()
            selected = { [object] = true }
            refreshObjects()
            showObjects(selected)
        end)
    end
end
do
    local armed = 0
    button(Editor, "HIDE / UNHIDE", UDim2.new(0, 5, 0, 103), UDim2.new(0.25, -5, 0, 18), Neon.soft, function()
        if activeJob or not model or not next(selected) then Status.Text = "Select objects first" return end
        Look.push()
        local hide = false
        for object in pairs(selected) do
            if not object.hidden then hide = true end
        end
        for object in pairs(selected) do
            object.hidden = hide or nil
            if object.folder then object.folder.Parent = not hide and previewFolder or nil end
        end
        refreshObjects()
        updateStats()
        Status.Text = hide and "Hidden: not saved to .build" or "Objects visible again"
    end)
    button(Editor, "DELETE OBJ", UDim2.new(0.25, 2, 0, 103), UDim2.new(0.25, -5, 0, 18), Neon.danger, function()
        if activeJob or not model or not next(selected) then Status.Text = "Select objects first" return end
        if os.clock() - armed > 3 then
            armed = os.clock()
            Status.Text = "Press DELETE OBJ again to confirm"
            return
        end
        armed = 0
        Look.push()
        for index = #model.objects, 1, -1 do
            local object = model.objects[index]
            if selected[object] then
                if object.folder then object.folder.Parent = nil end
                model.count -= #object.records
                table.remove(model.objects, index)
            end
        end
        selected = {}
        refreshObjects()
        updateStats()
        Status.Text = "Selected objects deleted"
    end)
end
local partMenu, colorMenu
local partButton
function editorButton(text, y, color, onClick)
    return button(Editor, text, UDim2.new(0.5, 2, 0, y), UDim2.new(0.5, -7, 0, 18), color, onClick)
end
partButton = editorButton("BLOCK FOR SELECTED", 5, Neon.deep, function()
    colorMenu.Visible = false
    partMenu.Visible = not partMenu.Visible
end)
editorButton("COLOR FOR SELECTED", 27, Neon.violet, function()
    partMenu.Visible = false
    colorMenu.Visible = not colorMenu.Visible
end)
editorButton("SHOW SELECTED", 49, Neon.soft, function()
    if not next(selected) then Status.Text = "Select objects first" return end
    showObjects(selected)
end)
editorButton("SHOW ALL PARTS", 71, Neon.ok, function()
    showObjects(nil)
end)
function paintSelected(color)
    colorMenu.Visible = false
    if not next(selected) then Status.Text = "Select objects first" return end
    Look.push()
    for object in pairs(selected) do object.color = color end
    recolor()
    Status.Text = color and "Color applied" or "Color reset"
end
do
    button(Editor, "SET ALPHA", UDim2.new(0.5, 2, 0, 93), UDim2.new(0.25, -5, 0, 18), Neon.deep, function()
        if not next(selected) then Status.Text = "Select objects first" return end
        Look.push()
        for object in pairs(selected) do object.transparency = Look.alpha end
        recolor()
        Status.Text = "Object alpha: " .. Look.alpha .. "% (from ALPHA slider)"
    end)
    button(Editor, "RESET", UDim2.new(0.75, -1, 0, 93), UDim2.new(0.25, -4, 0, 18), nil, function()
        if not next(selected) then Status.Text = "Select objects first" return end
        Look.push()
        for object in pairs(selected) do object.transparency, object.color = nil, nil end
        recolor()
        Status.Text = "Color and alpha reset"
    end)
end
partMenu = scroller(Editor, UDim2.new(0.5, 2, 0, 25), UDim2.new(0.5, -7, 1, -30))
partMenu.Visible, partMenu.ZIndex = false, 1000
for _, material in ipairs(materials) do
    menuItem(partMenu, material, function()
        Look.push()
        for object in pairs(selected) do object.material = material end
        partButton.Text = "BLOCK: " .. material
        partMenu.Visible = false
        respawn()
    end)
end
colorMenu = scroller(Editor, UDim2.new(0.5, 2, 0, 47), UDim2.new(0.5, -7, 1, -52))
colorMenu.Visible, colorMenu.ZIndex = false, 1000
menuItem(colorMenu, "AS COLOR 1 (sliders)", function() paintSelected(Color1) end)
for _, info in ipairs({
    { "WHITE", 255, 255, 255 }, { "GRAY", 128, 128, 128 }, { "BLACK", 20, 20, 20 },
    { "RED", 220, 40, 40 }, { "ORANGE", 255, 140, 0 }, { "YELLOW", 255, 220, 0 },
    { "GREEN", 40, 180, 60 }, { "CYAN", 0, 200, 220 }, { "BLUE", 30, 90, 230 },
    { "PURPLE", 130, 60, 200 }, { "PINK", 255, 100, 180 }, { "BROWN", 120, 75, 40 },
}) do
    local color = Color3.fromRGB(info[2], info[3], info[4])
    local item = menuItem(colorMenu, info[1], function() paintSelected(color) end)
    item.BackgroundColor3 = color
    item.TextStrokeTransparency = 0
end
function parseOBJ(content, scale)
    local vertices, objects, used = {}, {}, {}
    local current = { name = "Object_1", faces = {} }
    table.insert(objects, current)
    local lines = content:split("\n")
    for number, raw in ipairs(lines) do
        local line = raw:gsub("\r", ""):gsub("^%s+", "")
        local tokens = line:split(" ")
        if line:find("\t") or line:find("  ") then
            tokens = {}
            for token in line:gmatch("%S+") do table.insert(tokens, token) end
        end
        local kind = tokens[1]
        if kind == "v" then
            local x, y, z = tonumber(tokens[2]), tonumber(tokens[3]), tonumber(tokens[4])
            if not (x and y and z) then error("Bad vertex at line " .. number, 0) end
            table.insert(vertices, Vector3.new(x, y, z) * scale)
        elseif kind == "o" or kind == "g" then
            local name = line:match("^%a%s+(.+)$")
            if name then
                if #current.faces == 0 then
                    current.name = name
                else
                    current = { name = name, faces = {} }
                    table.insert(objects, current)
                end
            end
        elseif kind == "f" then
            local face = {}
            for i = 2, #tokens do
                local index = tonumber(tokens[i]:match("^([^/]+)"))
                if index then
                    if index < 0 then index = #vertices + index + 1 end
                    if vertices[index] then table.insert(face, index) end
                end
            end
            if #face >= 3 then table.insert(current.faces, face) end
        end
        if number % 100 == 0 then
            progress(number / #lines * 0.15)
            breathe()
        end
    end
    local result = {}
    for _, object in ipairs(objects) do
        if #object.faces > 0 then
            used[object.name] = (used[object.name] or 0) + 1
            if used[object.name] > 1 then object.name = object.name .. " #" .. used[object.name] end
            table.insert(result, object)
        end
    end
    return vertices, result
end
function localMesh(vertices, faces)
    local map, points, newFaces = {}, {}, {}
    for _, face in ipairs(faces) do
        local f = {}
        for _, i in ipairs(face) do
            if not map[i] then
                table.insert(points, vertices[i])
                map[i] = #points
            end
            table.insert(f, map[i])
        end
        table.insert(newFaces, f)
    end
    return points, newFaces
end
function simplify(points, faces, percent)
    local tris = {}
    for _, f in ipairs(faces) do
        for k = 2, #f - 1 do table.insert(tris, { f[1], f[k], f[k + 1] }) end
    end
    if percent >= 100 or #tris <= 4 then return points, faces end
    local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
    for _, p in ipairs(points) do low, high = low:Min(p), high:Max(p) end
    local function cluster(cell)
        local ids, sums, counts, map = {}, {}, {}, {}
        for i, p in ipairs(points) do
            local q = (p - low) / cell
            local key = string.format("%d_%d_%d", math.floor(q.X), math.floor(q.Y), math.floor(q.Z))
            local id = ids[key]
            if not id then
                id = #sums + 1
                ids[key], sums[id], counts[id] = id, Vector3.zero, 0
            end
            sums[id] += p
            counts[id] += 1
            map[i] = id
        end
        local out, seen = {}, {}
        for _, t in ipairs(tris) do
            local a, b, c = map[t[1]], map[t[2]], map[t[3]]
            if a ~= b and b ~= c and a ~= c then
                local order = { a, b, c }
                table.sort(order)
                local key = table.concat(order, "_")
                if not seen[key] then
                    seen[key] = true
                    table.insert(out, { a, b, c })
                end
            end
        end
        for i, sum in ipairs(sums) do sums[i] = sum / counts[i] end
        return sums, out
    end
    local target = math.max(4, #tris * percent / 100)
    local lo, hi = 0, (high - low).Magnitude
    local bestPoints, bestFaces = points, tris
    for _ = 1, 14 do
        local mid = (lo + hi) / 2
        if mid <= 0 then break end
        local p, f = cluster(mid)
        if #f > target then
            lo = mid
        else
            hi = mid
            if #f >= 4 then bestPoints, bestFaces = p, f end
        end
        breathe()
    end
    return bestPoints, bestFaces
end
function compute(content, key, scale, thick)
    if model and model.key == key and model.content == content then return model end
    local vertices, objects = parseOBJ(content, scale)
    if #objects == 0 then error("No OBJ faces found", 0) end
    local shape = Look.shape
    for i, v in ipairs(vertices) do vertices[i] = v * shape end
    if shape.X * shape.Y * shape.Z < 0 then
        for _, object in ipairs(objects) do
            for _, face in ipairs(object.faces) do
                for i = 1, math.floor(#face / 2) do
                    face[i], face[#face - i + 1] = face[#face - i + 1], face[i]
                end
            end
        end
    end
    local result = { key = key, content = content, objects = {}, count = 0, skipped = 0, groupColors = {}, planeColors = {}, polygons = 0, triangles = 0 }
    local function newGroup()
        table.insert(result.groupColors, Color3.fromRGB(math.random(0, 255), math.random(0, 255), math.random(0, 255)))
        return #result.groupColors
    end
    local function newPlane()
        local n = #result.planeColors + 1
        table.insert(result.planeColors, Color3.fromHSV((n * 0.618034) % 1, 0.8, 1))
        return n
    end
    local triCount = 0
    Geo.newTri = function()
        triCount += 1
        return triCount
    end
    local oldMaterials, oldColors, oldAlpha, oldHidden = {}, {}, {}, {}
    if model and model.content == content then
        for _, object in ipairs(model.objects) do
            oldMaterials[object.name] = object.material
            oldColors[object.name] = object.color
            oldAlpha[object.name] = object.transparency
            oldHidden[object.name] = object.hidden
        end
    end
    local seen = {}
    for index, object in ipairs(objects) do
        Status.Text = "Computing: " .. object.name
        Geo.onProgress = function(i, n)
            Status.Text = string.format("%s: triangle %d/%d", object.name, i, n)
        end
        local points, faces = localMesh(vertices, object.faces)
        points, faces = simplify(points, faces, Look.detail)
        local records = {}
        for _, face in ipairs(faces) do
            result.polygons += 1
            result.triangles += #face - 2
        end
        Geo.planes = Geo.findPlanes(points, faces, newPlane)
        if Mode == "Solid" then
            result.skipped += Geo.solid(points, faces, thick, Look.budget, records, newGroup)
        elseif Mode == "Edges" then
            result.skipped += Geo.solid(points, faces, thick, Look.budget, records, newGroup, true)
        elseif Mode == "Wire" then
            table.clear(seen)
            Geo.wire(points, faces, thick, records, newGroup, seen)
        else
            Geo.face(points, faces, thick, records, newGroup)
        end
        for i, record in ipairs(records) do record.index = result.count + i end
        result.count += #records
        local entry = {
            name = object.name, records = records, parts = {},
            material = oldMaterials[object.name] or defaultMaterial,
            color = oldColors[object.name],
            transparency = oldAlpha[object.name],
            hidden = oldHidden[object.name],
        }
        for _, record in ipairs(records) do record.owner = entry end
        table.insert(result.objects, entry)
        progress(0.15 + 0.55 * index / #objects)
    end
    local minY, maxY = math.huge, -math.huge
    for _, object in ipairs(result.objects) do
        for _, record in ipairs(object.records) do
            local y = record.cf.Position.Y
            minY, maxY = math.min(minY, y), math.max(maxY, y)
        end
    end
    result.minY, result.maxY = minY, maxY
    local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
    for _, object in ipairs(result.objects) do
        for _, record in ipairs(object.records) do
            low, high = low:Min(record.cf.Position), high:Max(record.cf.Position)
        end
    end
    result.low, result.high = low, high
    result.pivot = result.count > 0 and (low + high) / 2 or Vector3.zero
    return result
end
function makeTemplate()
    local p = Instance.new("Part")
    p.Anchored = true
    p.CastShadow = false
    p.CanCollide = false
    p.CanTouch = false
    p.CanQuery = true
    pcall(function() p.AudioCanCollide = false end)
    p.Material = Enum.Material.SmoothPlastic
    p.TopSurface = Enum.SurfaceType.Smooth
    p.BottomSurface = Enum.SurfaceType.Smooth
    return p
end
local pendingFolder = nil
local missingBlocks = {}
function gameTemplate(material)
    local folder = game:GetService("ReplicatedStorage"):FindFirstChild("BuildingParts")
    local source = folder and folder:FindFirstChild(material)
    if not source then return nil end
    local part = nil
    if source:IsA("BasePart") then
        part = source
    else
        part = source:IsA("Model") and source.PrimaryPart or nil
        if not part then
            local biggest = 0
            for _, d in ipairs(source:GetDescendants()) do
                if d:IsA("BasePart") then
                    local volume = d.Size.X * d.Size.Y * d.Size.Z
                    if volume > biggest then part, biggest = d, volume end
                end
            end
        end
    end
    if not part then return nil end
    local archivable = part.Archivable
    part.Archivable = true
    local clone = part:Clone()
    part.Archivable = archivable
    for _, child in ipairs(clone:GetChildren()) do
        if not (child:IsA("Texture") or child:IsA("Decal") or child:IsA("SurfaceAppearance") or child:IsA("DataModelMesh")) then
            child:Destroy()
        elseif child:IsA("SpecialMesh") and child.MeshType == Enum.MeshType.FileMesh then
            child:Destroy()
        end
    end
    clone.Anchored = true
    clone.CanCollide = false
    clone.CanTouch = false
    clone.CanQuery = true
    clone.CastShadow = false
    return clone
end
function spawnPreview()
    local templates = {}
    table.clear(missingBlocks)
    pendingFolder = Instance.new("Model")
    pendingFolder.Name = "OBJ_Preview"
    local done = 0
    for _, object in ipairs(model.objects) do
        object.folder = Instance.new("Model")
        object.folder.Name = object.name
        object.folder.Parent = not object.hidden and pendingFolder or nil
        table.clear(object.parts)
        local template = templates[object.material]
        if not template then
            template = gameTemplate(object.material)
            if not template then
                template = makeTemplate()
                table.insert(missingBlocks, object.material)
            end
            templates[object.material] = template
        end
        for i, record in ipairs(object.records) do
            local p = template:Clone()
            p.Size = record.size
            p.CFrame = worldCF(record)
            p.Color = colorFor(record)
            p.Transparency = alphaFor(record)
            p.Parent = object.folder
            object.parts[i] = p
            done += 1
            if done % 25 == 0 then
                progress(0.7 + 0.3 * done / model.count)
                Status.Text = "Spawning: " .. done .. "/" .. model.count
                breathe()
            end
        end
    end
    for _, template in pairs(templates) do template:Destroy() end
    previewFolder = pendingFolder
    pendingFolder = nil
    previewFolder.Parent = workspace
end
function removePreview()
    if previewFolder then previewFolder:Destroy() previewFolder = nil end
    if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
end
function missingText()
    if #missingBlocks == 0 then return "" end
    return " | нет модели: " .. table.concat(missingBlocks, ", ")
end
respawn = function()
    if activeJob or not model or not previewFolder then return end
    currentJob += 1
    activeJob = currentJob
    local success, err = pcall(function()
        removePreview()
        spawnPreview()
    end)
    activeJob = nil
    if success then
        progress(1)
        Status.Text = "Preview updated" .. missingText()
    else
        warn("[BALKON] " .. tostring(err))
        Status.Text = "Error: " .. tostring(err)
    end
end
function preview()
    if activeJob then Status.Text = "Already working..." return end
    local character = LocalPlayer.Character
    local root = character and character:FindFirstChild("HumanoidRootPart")
    if not root then Status.Text = "No Character!" return end
    if not isfile or not readfile then Status.Text = "File functions unavailable!" return end
    if not selectedFile or not isfile(selectedFile) then Status.Text = "Select an OBJ file!" return end
    local scale = tonumber(ScaleInput.Text)
    local thick = tonumber(ThickInput.Text)
    if not scale or scale <= 0 or not thick or thick < MIN_BLOCK_SIZE then
        Status.Text = "Scale > 0, Thick >= 0.05"
        return
    end
    local ok, content = pcall(readfile, selectedFile)
    if not ok or type(content) ~= "string" then Status.Text = "Could not read OBJ file!" return end
    currentJob += 1
    activeJob = currentJob
    lastWait = os.clock()
    local started = os.clock()
    local sx, sy, sz = tonumber(Look.sx.Text), tonumber(Look.sy.Text), tonumber(Look.sz.Text)
    local detail, limit = tonumber(Look.detailBox.Text), tonumber(Look.limitBox.Text)
    if not (sx and sy and sz and sx > 0 and sy > 0 and sz > 0) then
        activeJob = nil
        Status.Text = "Stretch X/Y/Z must be > 0"
        return
    end
    detail = math.clamp(detail or 100, 5, 100)
    local shape = Vector3.new(Look.mx and -sx or sx, Look.my and -sy or sy, Look.mz and -sz or sz)
    Geo.split = ColorMode == "Rainbow"
    local tooMany = false
    local success, err = pcall(function()
        local attempts = { { MAX_FILL, 1, 1 } }
        if limit and limit > 0 then
            for _, extra in ipairs({ { 8, 1, 1 }, { 4, 1, 1 }, { 4, 0.7, 1 }, { 4, 0.5, 1 }, { 4, 0.35, 1.5 },
                { 4, 0.2, 2 }, { 4, 0.1, 2.5 } }) do
                table.insert(attempts, extra)
            end
        end
        local result
        for n, try in ipairs(attempts) do
            Look.shape, Look.budget = shape, try[1]
            Look.detail = math.max(5, detail * try[2])
            local key = table.concat({ selectedFile, scale, thick * try[3], Mode, tostring(Solver.fast),
                tostring(Geo.split), tostring(shape), Look.budget, Look.detail }, "|")
            result = compute(content, key, scale, thick * try[3])
            tooMany = limit ~= nil and limit > 0 and result.count > limit
            if not tooMany then break end
            Status.Text = string.format("Limit: %d > %d, try %d", result.count, limit, n + 1)
        end
        table.clear(Look.undo)
        table.clear(Look.redo)
        removePreview()
        model = result
        selected = {}
        previewRotation = CFrame.identity
        previewOrigin = root.Position + Vector3.new(0, 20, 0)
        spawnPreview()
    end)
    activeJob = nil
    if success then
        refreshObjects()
        recolor()
        progress(1)
        Status.Text = string.format("Ready: %d parts, %d skipped, %.1fs", model.count, model.skipped, os.clock() - started) .. missingText()
        if tooMany then Status.Text = string.format("Over limit: %d parts (minimum reached)", model.count) end
    else
        if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
        progress(0)
        warn("[BALKON] " .. tostring(err))
        Status.Text = err == "cancelled" and "Cancelled" or ("Error: " .. tostring(err))
    end
    updateStats()
end
function findZone()
    local team = LocalPlayer.TeamColor.Name:lower()
    for _, obj in ipairs(workspace:GetChildren()) do
        if obj:IsA("BasePart") and obj.Name:find("Zone") and obj.Name:lower():find(team, 1, true) then
            return obj
        end
    end
    return nil
end
local SaveNameInput = input(Build, UDim2.fromOffset(10, 65), UDim2.new(1, -20, 0, 18), "", "Save name...")
function save()
    if activeJob then Status.Text = "Wait for preview..." return end
    local zone = findZone()
    if not zone then Status.Text = "Zone not found!" return end
    if not model or not previewFolder then Status.Text = "Create preview before saving!" return end
    if not writefile then Status.Text = "File functions unavailable!" return end
    local name = SaveNameInput.Text:gsub("^%s+", ""):gsub("%s+$", "")
    if name == "" then Status.Text = "Enter a model name before saving!" return end
    name = name:gsub('[<>:"/\\|%?%*]', "_")
    currentJob += 1
    activeJob = currentJob
    local success, err = pcall(function()
        local order, groups = {}, {}
        for _, object in ipairs(model.objects) do
            if object.hidden then continue end
            local list = groups[object.material]
            if not list then
                list = {}
                groups[object.material] = list
                table.insert(order, object.material)
            end
            for _, record in ipairs(object.records) do
                local cf = zone.CFrame:ToObjectSpace(worldCF(record))
                local rx, ry, rz = cf:ToEulerAnglesXYZ()
                local color = colorFor(record)
                local p, s = cf.Position, record.size
                table.insert(list, {
                    ShowShadow = true,
                    CanCollide = true,
                    Anchored = true,
                    Rotation = string.format("%.3f, %.3f, %.3f", math.deg(rx), math.deg(ry), math.deg(rz)),
                    Position = string.format("%.6f, %.6f, %.6f", p.X, p.Y, p.Z),
                    Size = string.format("%.6f, %.6f, %.6f", s.X, s.Y, s.Z),
                    ID = #list + 1,
                    Transparency = alphaFor(record),
                    Col = string.format("%.4f,%.4f,%.4f", color.R, color.G, color.B),
                })
                if #list % 100 == 0 then breathe() end
            end
        end
        writefile(name .. ".build", HttpService:JSONEncode({ order, groups }))
    end)
    activeJob = nil
    updateStats()
    Status.Text = success and ("Saved! Parts: " .. StatBlocks.Text) or ("Save failed: " .. tostring(err))
end
local FastBtn
FastBtn = button(Build, "SOLID: PRECISE", UDim2.new(1, -92, 0, 3), UDim2.fromOffset(82, 14), nil, function()
    Solver.fast = not Solver.fast
    FastBtn.Text = Solver.fast and "SOLID: FAST" or "SOLID: PRECISE"
end)
button(Build, "PREVIEW", UDim2.fromOffset(10, 42), UDim2.new(0.33, -10, 0, 20), Neon.purple, preview)
button(Build, "SAVE .BUILD", UDim2.new(0.33, 6, 0, 42), UDim2.new(0.33, -10, 0, 20), Neon.blue, save)
button(Build, "DELETE", UDim2.new(0.66, 6, 0, 42), UDim2.new(0.34, -14, 0, 20), nil, function()
    currentJob += 1
    removePreview()
    model = nil
    selected = {}
    previewOffset = Vector3.zero
    previewRotation = CFrame.identity
    refreshObjects()
    updateStats()
    progress(0)
    Status.Text = "Cleared"
end)
local Move = frame(Right, UDim2.fromOffset(8, 260), UDim2.new(0.55, -12, 0, 96))
label(Move, "8. MOVE MODEL", UDim2.fromOffset(8, 4), UDim2.fromOffset(100, 14))
local StepInput = input(Move, UDim2.new(1, -48, 0, 2), UDim2.fromOffset(40, 17), "1", "STEP")
function applyTransform()
    for _, object in ipairs(model.objects) do
        for i, part in ipairs(object.parts) do
            part.CFrame = worldCF(object.records[i])
        end
    end
end
function move(direction)
    if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
    local step = tonumber(StepInput.Text)
    if not step or step <= 0 then Status.Text = "Invalid STEP!" return end
    Look.push()
    previewOffset += direction * step
    applyTransform()
    Status.Text = "Model moved!"
end
local moves = {
    { "LEFT", Vector3.new(-1, 0, 0) }, { "UP", Vector3.new(0, 1, 0) }, { "RIGHT", Vector3.new(1, 0, 0) },
    { "BACK", Vector3.new(0, 0, 1) }, { "DOWN", Vector3.new(0, -1, 0) }, { "FORWARD", Vector3.new(0, 0, -1) },
}
for i, info in ipairs(moves) do
    local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
    button(Move, info[1], UDim2.new(col / 3, 4, 0, 24 + row * 30), UDim2.new(1/3, -8, 0, 24), nil, function()
        move(info[2])
    end)
end
local Rotate = frame(Right, UDim2.new(0.55, 2, 0, 260), UDim2.new(0.45, -10, 0, 96))
label(Rotate, "9. ROTATE", UDim2.fromOffset(8, 4), UDim2.fromOffset(70, 14))
local AngleInput = input(Rotate, UDim2.new(1, -88, 0, 2), UDim2.fromOffset(34, 17), "90", "DEG")
function rotate(rotation)
    if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
    Look.push()
    previewRotation = rotation and rotation * previewRotation or CFrame.identity
    applyTransform()
    Status.Text = rotation and "Model rotated!" or "Rotation reset"
end
button(Rotate, "RESET", UDim2.new(1, -50, 0, 2), UDim2.fromOffset(44, 17), nil, function() rotate(nil) end)
for row, axis in ipairs({ "X", "Y", "Z" }) do
    for col, sign in ipairs({ -1, 1 }) do
        button(Rotate, axis .. (sign > 0 and " +" or " −"), UDim2.new((col - 1) * 0.5, 4, 0, 23 + (row - 1) * 24),
            UDim2.new(0.5, -8, 0, 21), nil, function()
                local degrees = tonumber(AngleInput.Text)
                if not degrees then Status.Text = "Invalid angle!" return end
                local a = math.rad(degrees) * sign
                rotate(CFrame.Angles(axis == "X" and a or 0, axis == "Y" and a or 0, axis == "Z" and a or 0))
            end)
    end
end
do
    local function getTool(name)
        local backpack = LocalPlayer:FindFirstChild("Backpack")
        local character = LocalPlayer.Character
        local tool = (backpack and backpack:FindFirstChild(name)) or (character and character:FindFirstChild(name))
        return tool and tool:FindFirstChild("RF")
    end
    local function blocksFolder()
        local owner = LocalPlayer.Name
        pcall(function()
            if LocalPlayer.Settings.ShareBlocks.Value then
                owner = game:GetService("Teams")[LocalPlayer.Team.Name].TeamLeader.Value
            end
        end)
        local blocks = workspace:FindFirstChild("Blocks")
        return blocks and blocks:FindFirstChild(owner)
    end
    local function owned(material)
        local data = LocalPlayer:FindFirstChild("Data")
        local value = data and data:FindFirstChild(material)
        return value and value.Value or 0
    end
    local function needed()
        local need = {}
        for _, object in ipairs(model.objects) do
            if not object.hidden then
                for _, record in ipairs(object.records) do
                    local s = record.size
                    need[object.material] = (need[object.material] or 0) + math.max(s.X * s.Y * s.Z, 8) / 8
                end
            end
        end
        return need
    end
    local function run(job)
        local zone = findZone()
        if not zone then error("Zone not found!", 0) end
        local build, scaling, painting = getTool("BuildingTool"), getTool("ScalingTool"), getTool("PaintingTool")
        if not (build and scaling and painting) then error("Need Building, Scaling and Painting tools", 0) end
        local folder = blocksFolder()
        if not folder then error("Blocks folder not found", 0) end
        local list, need = {}, needed()
        for _, object in ipairs(model.objects) do
            if not object.hidden then
                for _, record in ipairs(object.records) do
                    local cf, s = worldCF(record), record.size
                    local offset = zone.CFrame:PointToObjectSpace(cf.Position)
                    if math.abs(offset.X) > zone.Size.X / 2 or math.abs(offset.Z) > zone.Size.Z / 2 then
                        error("Model is outside your zone: move it", 0)
                    end
                    table.insert(list, { cf = cf, size = s, material = object.material, color = colorFor(record) })
                end
            end
        end
        local missing = {}
        for material, amount in pairs(need) do
            local lack = math.ceil(amount) - owned(material)
            if lack > 0 then table.insert(missing, material .. " -" .. lack) end
        end
        if #missing > 0 then error("Not enough: " .. table.concat(missing, ", "), 0) end
        local paint, placed, fails = {}, 0, 0
        local function flush()
            if #paint == 0 then return end
            painting:InvokeServer(paint)
            paint = {}
        end
        for index, item in ipairs(list) do
            if currentJob ~= job then break end
            local block = nil
            local connection = folder.ChildAdded:Connect(function(child)
                if not block and child.Name == item.material then block = child end
            end)
            local ok, err = pcall(function()
                build:InvokeServer(item.material, owned(item.material), zone, CFrame.new(0, 10, 0), true)
                local started = os.clock()
                while not block and os.clock() - started < 5 do task.wait() end
            end)
            connection:Disconnect()
            if block then
                fails = 0
                scaling:InvokeServer(block, item.size, item.cf)
                table.insert(paint, { block, item.color })
                placed += 1
                if #paint >= 50 then flush() end
            else
                fails += 1
                if not ok then warn("[BALKON] " .. tostring(err)) end
                if fails >= 3 then
                    flush()
                    error("Server does not place blocks, stopped at " .. index, 0)
                end
            end
            Status.Text = string.format("Building: %d/%d", index, #list)
            progress(index / #list)
        end
        flush()
        return placed, #list
    end
    local row = new("Frame", { Position = UDim2.fromOffset(8, 360), Size = UDim2.new(1, -16, 0, 24), BackgroundTransparency = 1 }, Right)
    button(row, "AUTO BUILD", UDim2.fromOffset(0, 0), UDim2.new(0.3, -4, 1, 0), Neon.ok, function()
        if activeJob then Status.Text = "Already working..." return end
        if not model or not previewFolder then Status.Text = "Create preview first" return end
        currentJob += 1
        local job = currentJob
        activeJob = job
        local ok, placed, total = pcall(run, job)
        activeJob = nil
        if ok then
            Status.Text = string.format("%s: %d/%d blocks", currentJob == job and "Built" or "Stopped", placed, total)
        else
            warn("[BALKON] " .. tostring(placed))
            Status.Text = tostring(placed)
        end
    end)
    button(row, "STOP", UDim2.new(0.3, 0, 0, 0), UDim2.new(0.14, -4, 1, 0), Neon.danger, function()
        currentJob += 1
    end)
    button(row, "CHECK BLOCKS", UDim2.new(0.44, 0, 0, 0), UDim2.new(0.24, -4, 1, 0), Neon.blue, function()
        if not model then Status.Text = "Create preview first" return end
        local parts = {}
        for material, amount in pairs(needed()) do
            local need, have = math.ceil(amount), owned(material)
            table.insert(parts, string.format("%s %d/%d%s", material, have, need,
                have < need and " (-" .. (need - have) .. ")" or " OK"))
        end
        Status.Text = table.concat(parts, ", ")
        print("[BALKON] " .. Status.Text)
    end)
    local function restore(from, to)
        if activeJob or not model or not previewFolder then Status.Text = "Preview first!" return end
        local state = table.remove(from)
        if not state or state.model ~= model then Status.Text = "Nothing to restore" return end
        table.insert(to, Look.snapshot())
        local rebuild = #state.objects ~= #model.objects
        local objects, count = {}, 0
        for i, item in ipairs(state.objects) do
            local object = item.object
            if object.material ~= item.material then rebuild = true end
            object.color, object.transparency = item.color, item.transparency
            object.hidden, object.material = item.hidden, item.material
            objects[i] = object
            count += #object.records
        end
        model.objects, model.count = objects, count
        previewOffset, previewRotation = state.offset, state.rotation
        selected = {}
        if rebuild then
            respawn()
        else
            for _, object in ipairs(model.objects) do
                object.folder.Parent = not object.hidden and previewFolder or nil
            end
            applyTransform()
        end
        refreshObjects()
        recolor()
        updateStats()
        Status.Text = "Restored"
    end
    button(row, "UNDO", UDim2.new(0.68, 0, 0, 0), UDim2.new(0.16, -4, 1, 0), nil, function() restore(Look.undo, Look.redo) end)
    button(row, "REDO", UDim2.new(0.84, 0, 0, 0), UDim2.new(0.16, 0, 1, 0), nil, function() restore(Look.redo, Look.undo) end)
end
do
    local row = new("Frame", { Position = UDim2.fromOffset(8, 388), Size = UDim2.new(1, -144, 0, 24), BackgroundTransparency = 1 }, Right)
    button(row, "TO ZONE", UDim2.fromOffset(0, 0), UDim2.new(0.5, -4, 1, 0), Neon.soft, function()
        if activeJob or not model or not previewFolder then Status.Text = "Create preview first" return end
        local zone = findZone()
        if not zone then Status.Text = "Zone not found!" return end
        local low, high = Vector3.one * math.huge, Vector3.one * -math.huge
        for _, object in ipairs(model.objects) do
            if not object.hidden then
                for _, record in ipairs(object.records) do
                    local cf, h = worldCF(record), record.size / 2
                    local x, y, z = cf.RightVector * h.X, cf.UpVector * h.Y, cf.LookVector * h.Z
                    local reach = Vector3.new(math.abs(x.X) + math.abs(y.X) + math.abs(z.X),
                        math.abs(x.Y) + math.abs(y.Y) + math.abs(z.Y), math.abs(x.Z) + math.abs(y.Z) + math.abs(z.Z))
                    low, high = low:Min(cf.Position - reach), high:Max(cf.Position + reach)
                end
            end
        end
        if low.X > high.X then return end
        Look.push()
        local middle = (low + high) / 2
        previewOffset += Vector3.new(zone.Position.X - middle.X, zone.Position.Y + zone.Size.Y / 2 - low.Y, zone.Position.Z - middle.Z)
        applyTransform()
        local size = high - low
        Status.Text = string.format("Placed in zone. Size: %.1f x %.1f x %.1f", size.X, size.Y, size.Z)
    end)

    local spinning, start, passed = nil, nil, 0
    local spin
    local function stopSpin()
        if spinning and spinning == model then
            previewRotation = start
            if previewFolder then applyTransform() end
        end
        spinning, spin.Text = nil, "SPIN"
    end
    spin = button(row, "SPIN", UDim2.new(0.5, 0, 0, 0), UDim2.new(0.5, -4, 1, 0), Neon.violet, function()
        if spinning then stopSpin() return end
        if activeJob or not model or not previewFolder then Status.Text = "Create preview first" return end
        if model.count > 3000 then Status.Text = "Too many parts to spin (max 3000)" return end
        spinning, start, spin.Text = model, previewRotation, "STOP SPIN"
    end)
    connect(RunService.Heartbeat, function(dt)
        if not spinning then return end
        if activeJob or spinning ~= model or not previewFolder then stopSpin() return end
        passed += dt
        if passed < 0.05 then return end
        previewRotation = CFrame.Angles(0, passed * 0.8, 0) * previewRotation
        passed = 0
        applyTransform()
    end)
end

do
    local TOOL, ANCHOR = "BALKON TOOL", "BALKON_Anchor"
    for _, place in ipairs({ LocalPlayer:FindFirstChild("Backpack"), LocalPlayer.Character, workspace, CoreGui }) do
        for _, child in ipairs(place:GetChildren()) do
            if child.Name == TOOL or child.Name == ANCHOR then child:Destroy() end
        end
    end
    local anchor = new("Part", {
        Name = ANCHOR, Anchored = true, CanCollide = false, CanTouch = false, CanQuery = false,
        Transparency = 1, Size = Vector3.new(4, 4, 4),
    }, workspace)
    local moveHandles = new("Handles", { Name = TOOL, Style = Enum.HandlesStyle.Movement, Color3 = Neon.green, Visible = false }, CoreGui)
    local rotateHandles = new("ArcHandles", { Name = TOOL, Visible = false }, CoreGui)
    local equipped, mode = false, "MOVE"
    local modeButton
    modeButton = button(ScreenGui, "MODE: MOVE", UDim2.new(0.5, -75, 0, 10), UDim2.fromOffset(150, 34), Neon.purple, function()
        mode = mode == "MOVE" and "ROTATE" or mode == "ROTATE" and "SELECT" or "MOVE"
        modeButton.Text = "MODE: " .. mode
    end)
    modeButton.Visible = false
    local low, lastGesture = nil, 0
    local tool
    local function give()
        if tool then tool:Destroy() end
        tool = new("Tool", { Name = TOOL, RequiresHandle = false, CanBeDropped = false }, LocalPlayer:WaitForChild("Backpack"))
        equipped = false
        tool.Activated:Connect(function()
            if mode ~= "SELECT" or activeJob or not model or low or os.clock() - lastGesture < 0.5 then return end
            local target = LocalPlayer:GetMouse().Target
            if not target then return end
            for _, object in ipairs(model.objects) do
                if object.folder and target.Parent == object.folder then
                    selected[object] = not selected[object] or nil
                    refreshObjects()
                    Status.Text = (selected[object] and "Selected: " or "Unselected: ") .. object.name
                    return
                end
            end
        end)
        tool.Equipped:Connect(function() equipped = true end)
        tool.Unequipped:Connect(function() equipped = false end)
    end
    give()
    connect(LocalPlayer.CharacterAdded, function() task.wait(0.5) give() end)
    local savedCamera = nil
    local function lockCamera(on)
        local camera = workspace.CurrentCamera
        if on and not savedCamera then
            savedCamera = camera.CameraType
            camera.CameraType = Enum.CameraType.Scriptable
        elseif not on and savedCamera then
            camera.CameraType = savedCamera
            savedCamera = nil
        end
    end
    moveHandles.MouseButton1Down:Connect(function() lockCamera(true) end)
    rotateHandles.MouseButton1Down:Connect(function() lockCamera(true) end)
    connect(UserInputService.InputEnded, function(i)
        if isPointer(i) then lockCamera(false) end
    end)
    local pad = new("Frame", { Name = "Pad", Position = UDim2.new(1, -176, 0.5, -44), Size = UDim2.fromOffset(168, 76),
        BackgroundTransparency = 1, Visible = false }, ScreenGui)
    local moveNames = { "LEFT", "UP", "FWD", "RIGHT", "DOWN", "BACK" }
    local moveDirs = { Vector3.new(-1, 0, 0), Vector3.new(0, 1, 0), Vector3.new(0, 0, -1),
        Vector3.new(1, 0, 0), Vector3.new(0, -1, 0), Vector3.new(0, 0, 1) }
    local turnNames = { "X −", "Y −", "Z −", "X +", "Y +", "Z +" }
    local padButtons = {}
    for i = 1, 6 do
        local col, row = (i - 1) % 3, math.floor((i - 1) / 3)
        padButtons[i] = button(pad, "", UDim2.fromOffset(col * 57, row * 39), UDim2.fromOffset(53, 36), Neon.panel2, function()
            if mode == "MOVE" then
                move(moveDirs[i])
            elseif mode == "ROTATE" then
                local angle = math.rad(tonumber(AngleInput.Text) or 90) * (row == 0 and -1 or 1)
                rotate(CFrame.fromAxisAngle(Vector3.fromAxis(({ Enum.Axis.X, Enum.Axis.Y, Enum.Axis.Z })[col + 1]), angle))
            end
        end)
    end
    local allButton = button(ScreenGui, "Select all", UDim2.new(0, 12, 0.5, -20), UDim2.fromOffset(130, 36),
        Color3.fromRGB(125, 125, 125), function()
            if activeJob or not model then return end
            local every = true
            for _, object in ipairs(model.objects) do
                if not object.hidden and not selected[object] then every = false end
            end
            selected = {}
            if not every then
                for _, object in ipairs(model.objects) do
                    if not object.hidden then selected[object] = true end
                end
            end
            refreshObjects()
        end)
    allButton.TextColor3, allButton.TextSize, allButton.Visible = Color3.fromRGB(160, 255, 70), 14, false
    local box = new("Frame", { BackgroundColor3 = Neon.green, BackgroundTransparency = 0.8, Visible = false }, ScreenGui)
    new("UIStroke", { Color = Neon.green, Thickness = 2 }, box)
    local touches, high = {}, nil
    local function fingers()
        local n = 0
        for _ in pairs(touches) do n += 1 end
        return n
    end
    local function grow()
        for touch in pairs(touches) do
            local p = Vector2.new(touch.Position.X, touch.Position.Y)
            low = low and low:Min(p) or p
            high = high and high:Max(p) or p
        end
        box.Position = UDim2.fromOffset(low.X, low.Y)
        box.Size = UDim2.fromOffset(high.X - low.X, high.Y - low.Y)
        box.Visible = true
    end
    local function pick()
        if activeJob or not model or not previewFolder then return end
        if (high - low).Magnitude < 20 then return end
        local camera = workspace.CurrentCamera
        local found, count = {}, 0
        for _, object in ipairs(model.objects) do
            if not object.hidden then
                for _, part in ipairs(object.parts) do
                    local v = camera:WorldToScreenPoint(part.Position)
                    if v.Z > 0 and v.X >= low.X and v.X <= high.X and v.Y >= low.Y and v.Y <= high.Y then
                        found[object] = true
                        count += 1
                        break
                    end
                end
            end
        end
        selected = found
        refreshObjects()
        Status.Text = "Selected objects: " .. count
    end
    connect(UserInputService.TouchStarted, function(touch, processed)
        if processed or not equipped or mode ~= "SELECT" then return end
        touches[touch] = true
        if fingers() == 2 then
            low, high = nil, nil
            lockCamera(true)
            grow()
        end
    end)
    connect(UserInputService.TouchMoved, function(touch)
        if touches[touch] and low and fingers() >= 2 then grow() end
    end)
    connect(UserInputService.TouchEnded, function(touch)
        if not touches[touch] then return end
        touches[touch] = nil
        if low and box.Visible then
            box.Visible = false
            lastGesture = os.clock()
            pick()
        end
        if fingers() == 0 then
            low, high = nil, nil
            lockCamera(false)
        end
    end)
    local baseOffset, baseRotation = previewOffset, previewRotation
    moveHandles.MouseButton1Down:Connect(function() Look.push() baseOffset = previewOffset end)
    moveHandles.MouseDrag:Connect(function(face, distance)
        if activeJob or not model or not previewFolder then return end
        local step = tonumber(StepInput.Text)
        if step and step > 0 then distance = math.floor(distance / step + 0.5) * step end
        local target = baseOffset + Vector3.fromNormalId(face) * distance
        if target ~= previewOffset then
            previewOffset = target
            applyTransform()
        end
    end)
    local lastAngle = 0
    rotateHandles.MouseButton1Down:Connect(function() Look.push() baseRotation, lastAngle = previewRotation, 0 end)
    rotateHandles.MouseDrag:Connect(function(axis, angle)
        if activeJob or not model or not previewFolder then return end
        angle = math.rad(math.floor(math.deg(angle) / 5 + 0.5) * 5)
        if angle ~= lastAngle then
            lastAngle = angle
            previewRotation = CFrame.fromAxisAngle(Vector3.fromAxis(axis), angle) * baseRotation
            applyTransform()
        end
    end)
    connect(RunService.Heartbeat, function()
        local ready = equipped and model ~= nil and previewFolder ~= nil and not activeJob
        modeButton.Visible = equipped
        pad.Visible = equipped and mode ~= "SELECT"
        allButton.Visible = equipped and mode == "SELECT"
        for i, b in ipairs(padButtons) do
            b.Text = mode == "MOVE" and moveNames[i] or turnNames[i]
        end
        if not equipped then
            table.clear(touches)
            low, high = nil, nil
            box.Visible = false
            lockCamera(false)
        end
        if ready then
            local extent = model.high - model.low
            local side = math.max(4, extent.X, extent.Y, extent.Z)
            anchor.Size = Vector3.new(side, side, side)
            anchor.CFrame = CFrame.new(previewOrigin + previewOffset + model.pivot)
        end
        moveHandles.Adornee = ready and anchor or nil
        rotateHandles.Adornee = ready and anchor or nil
        moveHandles.Visible = ready and mode == "MOVE"
        rotateHandles.Visible = ready and mode == "ROTATE"
    end)
    Look.cleanup = function()
        lockCamera(false)
        tool:Destroy()
        anchor:Destroy()
        moveHandles:Destroy()
        rotateHandles:Destroy()
        for _, h in ipairs(highlights) do h:Destroy() end
    end
end
function tween(object, time, goal, style, direction)
    local t = TweenService:Create(object, TweenInfo.new(time, style or Enum.EasingStyle.Back, direction or Enum.EasingDirection.Out), goal)
    t:Play()
    return t
end
local busy, shownScale = false, 1
local Bubble = new("TextButton", {
    AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0, 60, 0.5, 0), Size = UDim2.fromOffset(0, 0),
    BackgroundColor3 = Color3.new(1, 1, 1), Text = "♛", TextColor3 = Neon.white, TextSize = 24,
    Font = Enum.Font.GothamBold, BorderSizePixel = 0, Visible = false, Active = true, Draggable = true,
    AutoButtonColor = false,
}, ScreenGui)
new("UICorner", { CornerRadius = UDim.new(1, 0) }, Bubble)
new("UIGradient", { Rotation = 90, Color = ColorSequence.new(Color3.fromRGB(130, 75, 255), Color3.fromRGB(255, 90, 20)) }, Bubble)
new("UIStroke", { Color = Color3.fromRGB(255, 170, 40), Thickness = 2, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, Bubble)
local pressedAt = Vector2.zero
Bubble.MouseButton1Down:Connect(function() pressedAt = Bubble.AbsolutePosition end)
Bubble.MouseButton1Click:Connect(function()
    if busy or (Bubble.AbsolutePosition - pressedAt).Magnitude > 6 then return end
    busy = true
    tween(Bubble, 0.2, { Size = UDim2.fromOffset(0, 0) }, Enum.EasingStyle.Back, Enum.EasingDirection.In).Completed:Wait()
    Bubble.Visible = false
    Main.Visible = true
    tween(uiScale, 0.3, { Scale = shownScale }).Completed:Wait()
    busy = false
end)
button(Header, "—", UDim2.new(1, -54, 0, 9), UDim2.fromOffset(22, 22), nil, function()
    if busy then return end
    busy = true
    shownScale = uiScale.Scale
    tween(uiScale, 0.25, { Scale = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.In).Completed:Wait()
    Main.Visible = false
    Bubble.Visible = true
    tween(Bubble, 0.3, { Size = UDim2.fromOffset(52, 52) })
    busy = false
end)
button(Header, "X", UDim2.new(1, -28, 0, 9), UDim2.fromOffset(22, 22), Neon.danger, function()
    if busy then return end
    busy = true
    currentJob += 1
    if pendingFolder then pendingFolder:Destroy() pendingFolder = nil end
    tween(Main, 0.35, { Rotation = 12 }, Enum.EasingStyle.Quad, Enum.EasingDirection.In)
    tween(uiScale, 0.35, { Scale = 0 }, Enum.EasingStyle.Back, Enum.EasingDirection.In).Completed:Wait()
    for _, c in ipairs(connections) do c:Disconnect() end
    Look.cleanup()
    ScreenGui:Destroy()
end)
local ScalePanel = frame(Main, UDim2.new(1, -128, 1, -34), UDim2.fromOffset(120, 26))
ScalePanel.ZIndex = 500
local autoScale = true
local ScaleLabel = label(ScalePanel, "100%", UDim2.fromOffset(28, 2), UDim2.fromOffset(64, 22))
ScaleLabel.TextXAlignment = Enum.TextXAlignment.Center
function setUIScale(v)
    uiScale.Scale = v
    ScaleLabel.Text = math.floor(v * 100 + 0.5) .. "%"
end
function fitUI()
    local camera = workspace.CurrentCamera
    if not autoScale or not camera then return end
    local size = camera.ViewportSize
    setUIScale(math.clamp(math.min(size.X * 0.94 / 760, size.Y * 0.86 / 520), 0.55, 1))
end
button(ScalePanel, "−", UDim2.fromOffset(2, 2), UDim2.fromOffset(24, 22), nil, function()
    autoScale = false
    setUIScale(math.clamp(uiScale.Scale - 0.05, 0.55, 1.4))
end)
button(ScalePanel, "+", UDim2.fromOffset(94, 2), UDim2.fromOffset(24, 22), nil, function()
    autoScale = false
    setUIScale(math.clamp(uiScale.Scale + 0.05, 0.55, 1.4))
end)
connect(workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"), fitUI)
fitUI()
updateStats()
do
    local layer = new("Frame", {
        Name = "Fire", Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, ClipsDescendants = true, ZIndex = 0,
    }, Main)
    for _, object in ipairs(Main:GetDescendants()) do
        if object:IsA("Frame") or object:IsA("ScrollingFrame") then
            if object.BackgroundColor3 == Neon.panel or object.BackgroundColor3 == Neon.panel2 then
                object.BackgroundTransparency = math.max(object.BackgroundTransparency, 0.35)
            end
        end
    end
    if getcustomasset and isfile and isfile("fire.jpg") then
        local ok, asset = pcall(getcustomasset, "fire.jpg")
        if ok then
            new("ImageLabel", {
                Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, Image = asset,
                ScaleType = Enum.ScaleType.Crop, ImageTransparency = 0.1, ZIndex = 0,
            }, layer)
        end
    end
    local function ellipse(color, transparency)
        local f = new("Frame", {
            AnchorPoint = Vector2.new(0.5, 0.5), BorderSizePixel = 0, ZIndex = 0,
            BackgroundColor3 = color, BackgroundTransparency = transparency,
        }, layer)
        new("UICorner", { CornerRadius = UDim.new(1, 0) }, f)
        new("UIGradient", {
            Rotation = 90,
            Transparency = NumberSequence.new({
                NumberSequenceKeypoint.new(0, 0.9), NumberSequenceKeypoint.new(0.6, 0), NumberSequenceKeypoint.new(1, 0.6),
            }),
        }, f)
        return f
    end
    local rgb = Color3.fromRGB
    local function ramp(stops, t)
        local i = math.min(#stops - 1, math.floor(t * (#stops - 1)) + 1)
        return stops[i]:Lerp(stops[i + 1], t * (#stops - 1) - (i - 1))
    end
    local layers = {
        { count = 14, parts = 11, height = 330, width = 44, alpha = 0.55, speed = 0.8,
          colors = { rgb(75, 10, 220), rgb(45, 0, 190), rgb(20, 0, 110) } },
        { count = 18, parts = 9, height = 230, width = 32, alpha = 0.45, speed = 1.2,
          colors = { rgb(170, 80, 255), rgb(105, 25, 245), rgb(45, 0, 180) } },
        { count = 22, parts = 7, height = 130, width = 22, alpha = 0.35, speed = 1.8,
          colors = { rgb(255, 215, 255), rgb(200, 120, 255), rgb(100, 30, 240) } },
    }
    local tongues = {}
    for index, info in ipairs(layers) do
        for n = 1, info.count do
            local tongue = {
                info = info, x = (n - 0.5 + (math.random() - 0.5) * 0.8) / info.count,
                seed = math.random() * 100 + index * 37, parts = {},
            }
            for k = 1, info.parts do
                local t = (k - 1) / (info.parts - 1)
                tongue.parts[k] = ellipse(ramp(info.colors, t), info.alpha + t * 0.3)
                tongue.parts[k]:SetAttribute("Glow", t)
                tongue.parts[k]:SetAttribute("Layer", index)
            end
            table.insert(tongues, tongue)
        end
    end
    local sparks = {}
    for i = 1, 30 do
        sparks[i] = { frame = ellipse(rgb(190, 130, 255), 0.2), x = math.random(), life = math.random(), speed = 0.2 + math.random() * 0.4 }
        sparks[i].frame:SetAttribute("Glow", 0)
        sparks[i].frame:SetAttribute("Layer", 3)
    end
    local passed = 0
    connect(RunService.Heartbeat, function(dt)
        if not Main.Visible or not layer.Visible then return end
        passed += dt
        if passed < 1 / 30 then return end
        local step, now = passed, os.clock()
        passed = 0
        for _, tongue in ipairs(tongues) do
            local info, seed = tongue.info, tongue.seed
            local tall = info.height * math.clamp(0.8 + math.noise(seed, now * info.speed) * 1.1, 0.35, 1.25)
            local segment = tall / info.parts
            for k, part in ipairs(tongue.parts) do
                local t = (k - 1) / (info.parts - 1)
                local bend = math.noise(seed + 7, t * 2.2 - now * info.speed * 1.6) * 70 * t
                local w = info.width * (1 - t * 0.85) * (1 + math.noise(seed + 13, t * 4 - now * 3) * 0.7)
                part.Position = UDim2.new(tongue.x, bend, 1, 6 - t * tall)
                part.Size = UDim2.fromOffset(math.max(3, w), segment * 2.3)
            end
        end
        for _, p in ipairs(sparks) do
            p.life += step * p.speed
            if p.life >= 1 then p.life, p.x = 0, math.random() end
            p.frame.Position = UDim2.new(p.x, math.sin(now * 2 + p.speed * 40) * 18, 1, -40 - p.life * 340)
            p.frame.Size = UDim2.fromOffset(3, 8 * (1 - p.life) + 2)
            p.frame.BackgroundTransparency = 0.15 + p.life * 0.8
        end
    end)
end
do
    local FILE = "balkon_settings.json"
    local rgb = Color3.fromRGB
    local defaults = { theme = "Neon", alpha = 0, text = 1, round = 6, fire = true, anim = true,
        lock = false, toast = true, pad = 1, scale = 0, lang = "en" }
    local cfg = table.clone(defaults)
    pcall(function()
        if isfile and isfile(FILE) then
            for k, v in pairs(HttpService:JSONDecode(readfile(FILE))) do
                if type(v) == type(defaults[k]) then cfg[k] = v end
            end
        end
    end)
    local baseText, baseAlpha = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
    local function style(o)
        if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then
            baseText[o] = baseText[o] or o.TextSize
            o.TextSize = math.floor(baseText[o] * cfg.text + 0.5)
        end
        if o:IsA("UICorner") and o.CornerRadius.Scale == 0 then
            o.CornerRadius = UDim.new(0, cfg.round)
        end
        if (o:IsA("Frame") or o:IsA("ScrollingFrame")) and (o == Main or o.Parent == Main or o.Parent == Right) then
            baseAlpha[o] = baseAlpha[o] or o.BackgroundTransparency
            if baseAlpha[o] < 1 then
                o.BackgroundTransparency = baseAlpha[o] + (1 - baseAlpha[o]) * cfg.alpha / 100
            end
        end
    end
    local FILE_THEMES = "balkon_themes.json"
    local ROLES = { "bg", "panel", "panel2", "dark", "input", "stroke", "track", "purple", "blue", "soft", "deep",
        "violet", "ok", "danger", "white", "muted", "green", "glow1", "glow2", "glow3" }
    local TITLES = { bg = "Background", panel = "Panels", panel2 = "Buttons", dark = "Dark panels", input = "Input fields",
        stroke = "Borders", track = "Slider tracks", purple = "Accent", blue = "Second accent", soft = "Soft buttons",
        deep = "Deep buttons", violet = "Paint button", ok = "Build button", danger = "Danger buttons", white = "Text",
        muted = "Muted text", green = "Status", glow1 = "Glow back", glow2 = "Glow middle", glow3 = "Glow front" }
    local presets = {
        { "Crimson", rgb(120,10,45), rgb(205,30,75), rgb(160,40,110), rgb(255,90,120) },
        { "Mints", rgb(20,110,100), rgb(20,160,130), rgb(30,140,170), rgb(140,255,210) },
        { "Galaxy", rgb(50,30,120), rgb(110,70,220), rgb(50,80,200), rgb(170,150,255) },
        { "Fire", rgb(130,45,0), rgb(225,90,10), rgb(200,40,20), rgb(255,180,40) },
        { "Water", rgb(0,50,120), rgb(20,110,220), rgb(20,160,210), rgb(120,210,255) },
        { "Blood", rgb(70,0,5), rgb(150,0,15), rgb(100,10,30), rgb(230,30,30) },
        { "Ocean", rgb(0,70,95), rgb(0,140,165), rgb(20,95,180), rgb(70,230,220) },
        { "Neon", rgb(65,60,120), rgb(130,75,255), rgb(45,130,255), rgb(200,120,255) },
        { "Cyberpunk", rgb(90,20,120), rgb(230,30,160), rgb(120,50,230), rgb(0,240,255) },
        { "Aurora", rgb(10,80,90), rgb(30,160,130), rgb(110,80,200), rgb(120,255,170) },
        { "Sunset", rgb(120,50,70), rgb(230,100,60), rgb(210,60,130), rgb(255,180,110) },
        { "Midnight", rgb(20,25,60), rgb(55,70,150), rgb(40,55,110), rgb(100,130,220) },
        { "Emerald", rgb(0,85,50), rgb(0,160,90), rgb(20,120,100), rgb(90,255,160) },
        { "Amethyst", rgb(80,30,110), rgb(150,70,200), rgb(110,60,170), rgb(220,150,255) },
        { "Toxic", rgb(50,90,0), rgb(80,160,0), rgb(120,140,0), rgb(170,255,0) },
        { "Arctic", rgb(90,140,175), rgb(60,145,200), rgb(100,160,190), rgb(225,250,255) },
        { "Solar", rgb(125,95,0), rgb(190,145,0), rgb(200,110,0), rgb(255,225,70) },
        { "Shadow", rgb(14,14,16), rgb(55,55,62), rgb(42,42,50), rgb(90,90,105) },
        { "Rose", rgb(130,55,85), rgb(210,90,140), rgb(180,100,170), rgb(255,180,205) },
        { "Plasma", rgb(70,10,150), rgb(160,40,255), rgb(20,90,255), rgb(0,200,255) },
        { "Lava", rgb(105,15,0), rgb(215,50,0), rgb(230,110,0), rgb(255,80,0) },
        { "Diamond", rgb(75,100,130), rgb(100,140,180), rgb(120,130,170), rgb(200,235,255) },
        { "Forest", rgb(40,80,35), rgb(70,130,55), rgb(120,100,50), rgb(160,210,90) },
        { "Holographic", rgb(80,70,130), rgb(150,90,220), rgb(0,150,190), rgb(255,140,210) },
    }
    local animated = { Aurora = 0.35, Holographic = 1 }
    local black, white = Color3.new(0, 0, 0), Color3.new(1, 1, 1)

    local function build(p)
        local base, accent, second, glow = p[2], p[3], p[4], p[5]
        local function shade(t) return black:Lerp(base, t) end
        return {
            bg = shade(0.09), panel = shade(0.17), panel2 = shade(0.27), dark = shade(0.13), input = shade(0.31),
            stroke = shade(0.75), track = shade(0.4), purple = accent, blue = second,
            soft = second:Lerp(black, 0.3), deep = second:Lerp(black, 0.55), violet = accent:Lerp(black, 0.35),
            ok = rgb(30, 115, 80):Lerp(accent, 0.2), danger = rgb(130, 35, 60):Lerp(accent, 0.15),
            white = white:Lerp(accent, 0.08), muted = rgb(145, 145, 160):Lerp(glow, 0.2),
            green = glow:Lerp(white, 0.25), glow1 = accent:Lerp(black, 0.3), glow2 = accent, glow3 = glow,
        }
    end

    local store = { custom = {}, fav = {} }
    pcall(function()
        if isfile and isfile(FILE_THEMES) then
            local data = HttpService:JSONDecode(readfile(FILE_THEMES))
            if type(data.custom) == "table" then store.custom = data.custom end
            if type(data.fav) == "table" then store.fav = data.fav end
        end
    end)
    local function saveThemes()
        if writefile then pcall(writefile, FILE_THEMES, HttpService:JSONEncode(store)) end
    end

    local function paletteOf(name)
        local own = store.custom[name]
        if own then
            local palette = build(presets[8])
            for _, role in ipairs(ROLES) do
                pcall(function() palette[role] = Color3.fromHex(own[role]) end)
            end
            return palette
        end
        for _, p in ipairs(presets) do
            if p[1] == name then return build(p) end
        end
        return nil
    end

    local function names()
        local list, own = {}, {}
        for _, p in ipairs(presets) do table.insert(list, p[1]) end
        for name in pairs(store.custom) do table.insert(own, name) end
        table.sort(own)
        for _, name in ipairs(own) do table.insert(list, name) end
        local order = {}
        for i, name in ipairs(list) do order[name] = i end
        table.sort(list, function(a, b)
            local fa, fb = store.fav[a] == true, store.fav[b] == true
            if fa ~= fb then return fa end
            return order[a] < order[b]
        end)
        return list
    end

    local function unique(palette)
        local used, out = {}, {}
        for _, role in ipairs(ROLES) do
            local c = palette[role]
            while used[c:ToHex()] do
                local r, g, b = math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5)
                c = rgb(r, g, b < 255 and b + 1 or b - 7)
            end
            used[c:ToHex()] = true
            out[role] = c
        end
        return out
    end

    local current = {}
    for _, role in ipairs(ROLES) do current[role] = Neon[role] or Neon.purple end
    current = unique(current)
    local running = {}

    local glowStroke = new("UIStroke", { Thickness = 2, Color = white, Transparency = 0.2 }, Main)
    local glowGradient = new("UIGradient", {}, glowStroke)
    local line = new("Frame", { Position = UDim2.new(0, 8, 1, -3), Size = UDim2.new(1, -16, 0, 2),
        BorderSizePixel = 0, BackgroundColor3 = white }, Header)
    local lineGradient = new("UIGradient", {}, line)
    local headerGradient = new("UIGradient", { Rotation = 15 }, Header)

    local function fixed(o)
        return o:FindFirstAncestor("Cards") ~= nil or o == line or o == glowStroke
    end

    local function shadeButton(o)
        if not o:IsA("TextButton") or fixed(o) then return end
        local shade = o:FindFirstChild("Shade")
        if not shade then
            if o:FindFirstChildOfClass("UIGradient") then return end
            shade = new("UIGradient", { Name = "Shade", Rotation = 90 }, o)
        end
        shade.Color = ColorSequence.new(white, white:Lerp(current.purple, 0.3))
    end

    local function decorate(shift)
        local function turn(c)
            local h, sat, v = c:ToHSV()
            return Color3.fromHSV((h + shift) % 1, sat, v)
        end
        local flow = ColorSequence.new({
            ColorSequenceKeypoint.new(0, turn(current.glow2)),
            ColorSequenceKeypoint.new(0.5, turn(current.glow3)),
            ColorSequenceKeypoint.new(1, turn(current.blue)),
        })
        glowGradient.Color, lineGradient.Color = flow, flow
        headerGradient.Color = ColorSequence.new(white, white:Lerp(turn(current.glow3), 0.45))
        local fire = Main:FindFirstChild("Fire")
        if fire then
            local layers = { current.glow1, current.glow2, current.glow3 }
            for _, o in ipairs(fire:GetChildren()) do
                local t = o:GetAttribute("Glow")
                if t then o.BackgroundColor3 = turn(layers[o:GetAttribute("Layer")]):Lerp(black, t * 0.5) end
            end
        end
    end

    local function setPalette(palette, smooth)
        for _, item in ipairs(running) do
            item[4]:Cancel()
            pcall(function() item[1][item[2]] = item[3] end)
        end
        table.clear(running)
        local target, map = unique(palette), {}
        for _, role in ipairs(ROLES) do
            map[current[role]:ToHex()] = target[role]
            if Neon[role] then Neon[role] = target[role] end
        end
        current = target
        for _, o in ipairs(ScreenGui:GetDescendants()) do
            if not fixed(o) and not o:GetAttribute("Glow") then
                local props = {}
                if o:IsA("UIStroke") then
                    props = { "Color" }
                elseif o:IsA("GuiObject") then
                    props = { "BackgroundColor3" }
                    if o:IsA("TextLabel") or o:IsA("TextButton") or o:IsA("TextBox") then table.insert(props, "TextColor3") end
                    if o:IsA("TextBox") then table.insert(props, "PlaceholderColor3") end
                end
                for _, prop in ipairs(props) do
                    local value = map[o[prop]:ToHex()]
                    if value and value ~= o[prop] then
                        if smooth and cfg.anim then
                            local tween = TweenService:Create(o, TweenInfo.new(0.4), { [prop] = value })
                            table.insert(running, { o, prop, value, tween })
                            tween:Play()
                        else
                            o[prop] = value
                        end
                    end
                end
                shadeButton(o)
            end
        end
        decorate(0)
    end

    local passed, phase = 0, 0
    connect(RunService.Heartbeat, function(dt)
        passed += dt
        local speed = animated[cfg.theme]
        if passed < 0.1 or not speed or not cfg.anim or not Main.Visible then return end
        phase += passed * speed * 0.12
        passed = 0
        glowGradient.Rotation = (phase * 360) % 360
        decorate(speed >= 1 and phase % 1 or math.sin(phase * 6) * 0.08)
    end)

    local function overlay(z)
        local f = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
        f.Visible, f.ZIndex, f.Active = false, z, true
        return f
    end
    local gallery, editor = overlay(2100), overlay(2200)

    local search = input(gallery, UDim2.fromOffset(8, 8), UDim2.fromOffset(200, 26), "", "Search theme...")
    local favOnly = false
    local cards = new("ScrollingFrame", { Name = "Cards", Position = UDim2.fromOffset(8, 42), Size = UDim2.new(1, -16, 1, -50),
        BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 4, CanvasSize = UDim2.new() }, gallery)
    local grid = new("UIGridLayout", { CellSize = UDim2.fromOffset(174, 92), CellPadding = UDim2.fromOffset(6, 6),
        SortOrder = Enum.SortOrder.LayoutOrder }, cards)
    connect(grid:GetPropertyChangedSignal("AbsoluteContentSize"), function()
        cards.CanvasSize = UDim2.fromOffset(0, grid.AbsoluteContentSize.Y / math.max(uiScale.Scale, 0.1) + 8)
    end)

    local refresh, openEditor

    local function choose(name)
        local palette = paletteOf(name)
        if not palette then name, palette = "Neon", paletteOf("Neon") end
        cfg.theme = name
        setPalette(palette, true)
        refreshModes()
        if writefile then pcall(writefile, FILE, HttpService:JSONEncode(cfg)) end
        refresh()
    end

    refresh = function()
        for _, c in ipairs(cards:GetChildren()) do
            if c:IsA("TextButton") then c:Destroy() end
        end
        local query = search.Text:lower()
        for index, name in ipairs(names()) do
            if name:lower():find(query, 1, true) and (not favOnly or store.fav[name]) then
                local p = paletteOf(name)
                local card = button(cards, "", UDim2.new(), UDim2.new(), p.bg, function() choose(name) end)
                card.LayoutOrder = index
                new("UIStroke", { Color = name == cfg.theme and p.glow3 or p.stroke, Thickness = name == cfg.theme and 3 or 1,
                    ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, card)
                local sample = frame(card, UDim2.fromOffset(6, 24), UDim2.fromOffset(162, 36), p.panel)
                sample.Active = false
                for k, role in ipairs({ "purple", "blue", "panel2", "glow3", "ok", "danger" }) do
                    local dot = frame(sample, UDim2.fromOffset(6 + (k - 1) * 26, 8), UDim2.fromOffset(20, 20), p[role])
                    dot.Active = false
                end
                local title = label(card, name, UDim2.fromOffset(8, 4), UDim2.fromOffset(136, 18), 11, p.white)
                title.TextTruncate = Enum.TextTruncate.AtEnd
                button(card, store.fav[name] and "★" or "☆", UDim2.fromOffset(148, 2), UDim2.fromOffset(22, 20), p.panel2, function()
                    store.fav[name] = not store.fav[name] or nil
                    saveThemes()
                    refresh()
                end).TextColor3 = p.glow3
                button(card, "EDIT", UDim2.fromOffset(6, 66), UDim2.fromOffset(78, 20), p.purple, function()
                    openEditor(name)
                end).TextColor3 = p.white
                if store.custom[name] then
                    local armed = false
                    local remove
                    remove = button(card, "DELETE", UDim2.fromOffset(90, 66), UDim2.fromOffset(78, 20), p.danger, function()
                        if not armed then
                            armed, remove.Text = true, "CONFIRM?"
                            return
                        end
                        store.custom[name], store.fav[name] = nil, nil
                        saveThemes()
                        if cfg.theme == name then choose("Neon") else refresh() end
                    end)
                    remove.TextColor3 = p.white
                end
            end
        end
    end
    search:GetPropertyChangedSignal("Text"):Connect(function() refresh() end)

    local function top(text, x, w, color, action)
        return button(gallery, text, UDim2.fromOffset(x, 8), UDim2.fromOffset(w, 26), color, action)
    end
    local favButton
    favButton = top("★ FAVORITES", 214, 100, nil, function()
        favOnly = not favOnly
        favButton.Text = favOnly and "SHOW ALL" or "★ FAVORITES"
        refresh()
    end)
    top("RANDOM THEME", 320, 108, Neon.blue, function()
        local list = names()
        local at = table.find(list, cfg.theme) or 1
        choose(list[(at - 1 + math.random(1, #list - 1)) % #list + 1])
    end)
    top("RESET THEME", 434, 100, Neon.danger, function() choose("Neon") end)
    top("+ CREATE", 540, 90, Neon.ok, function() openEditor(cfg.theme, true) end)
    top("CLOSE", 636, 90, nil, function() gallery.Visible = false end)

    local draft, draftName, role, before = nil, nil, "purple", nil
    label(editor, "THEME EDITOR", UDim2.fromOffset(12, 8), UDim2.fromOffset(200, 22), 14)
    local roleList = scroller(editor, UDim2.fromOffset(8, 36), UDim2.new(0, 280, 1, -44))
    local nameBox = input(editor, UDim2.fromOffset(300, 36), UDim2.fromOffset(300, 28), "", "Theme name")
    local roleLabel = label(editor, "", UDim2.fromOffset(300, 74), UDim2.fromOffset(300, 20), 12)
    local swatch = frame(editor, UDim2.fromOffset(300, 98), UDim2.fromOffset(90, 30), Color3.new(1, 0, 1))
    swatch:SetAttribute("Glow", 0)
    local hexBox = input(editor, UDim2.fromOffset(398, 98), UDim2.fromOffset(202, 30), "", "#RRGGBB")
    local sliders, roleButtons = {}, {}

    local function show()
        local c = draft[role]
        roleLabel.Text = TITLES[role]
        swatch.BackgroundColor3 = c
        hexBox.Text = "#" .. c:ToHex():upper()
        sliders[1].set(c.R * 255)
        sliders[2].set(c.G * 255)
        sliders[3].set(c.B * 255)
        for key, b in pairs(roleButtons) do
            b.Text = (key == role and "▶  " or "") .. TITLES[key] .. "   #" .. draft[key]:ToHex():upper()
        end
    end

    local pending = false
    local function change(color)
        draft[role] = color
        show()
        if pending then return end
        pending = true
        task.delay(0.1, function()
            pending = false
            if editor.Visible then
                setPalette(draft, false)
                refreshModes()
                show()
            end
        end)
    end

    local sliderPanel = frame(editor, UDim2.fromOffset(300, 138), UDim2.fromOffset(300, 66), Neon.dark)
    for i, channel in ipairs({ "R", "G", "B" }) do
        sliders[i] = slider(sliderPanel, channel, 8 + (i - 1) * 18, 0, 255, 0, function()
            change(rgb(sliders[1].get(), sliders[2].get(), sliders[3].get()))
        end)
    end
    hexBox.FocusLost:Connect(function()
        local ok, color = pcall(Color3.fromHex, hexBox.Text)
        if ok then change(color) else show() end
    end)

    for i, key in ipairs(ROLES) do
        roleButtons[key] = button(roleList, key, UDim2.new(), UDim2.new(1, -6, 0, 24), nil, function()
            role = key
            show()
        end)
        roleButtons[key].LayoutOrder = i
    end

    openEditor = function(name, create)
        local source = paletteOf(name) or paletteOf("Neon")
        draft = table.clone(source)
        before = cfg.theme
        if store.custom[name] and not create then
            draftName = name
        else
            local n = 1
            while store.custom["Custom " .. n] do n += 1 end
            draftName = "Custom " .. n
        end
        nameBox.Text = draftName
        gallery.Visible, editor.Visible = false, true
        setPalette(draft, true)
        show()
    end

    button(editor, "SAVE THEME", UDim2.fromOffset(300, 214), UDim2.fromOffset(146, 34), Neon.ok, function()
        local name = nameBox.Text:gsub("^%s+", ""):gsub("%s+$", "")
        if name == "" then name = draftName end
        for _, p in ipairs(presets) do
            if p[1]:lower() == name:lower() then name = name .. " (my)" end
        end
        local saved = {}
        for _, key in ipairs(ROLES) do saved[key] = draft[key]:ToHex() end
        if store.custom[draftName] and name ~= draftName then
            store.fav[name], store.fav[draftName] = store.fav[draftName], nil
            store.custom[draftName] = nil
        end
        store.custom[name] = saved
        saveThemes()
        editor.Visible, gallery.Visible = false, true
        choose(name)
    end)
    button(editor, "CANCEL", UDim2.fromOffset(454, 214), UDim2.fromOffset(146, 34), Neon.danger, function()
        editor.Visible, gallery.Visible = false, true
        choose(before)
    end)

    local RU = {
        ["BLOCK COUNT"] = "БЛОКИ",
        ["OBJECTS"] = "ОБЪЕКТЫ",
        ["POLYGONS"] = "ПОЛИГОНЫ",
        ["TRIANGLES"] = "ТРЕУГОЛЬНИКИ",
        ["Build a Boat for Treasure • OBJ Import System"] = "Build a Boat for Treasure • Импорт OBJ",
        ["1. IMPORT"] = "1. ИМПОРТ",
        ["SELECT OBJ FILE"] = "ВЫБРАТЬ OBJ",
        ["File browsing unavailable"] = "Просмотр файлов недоступен",
        ["Cannot read files"] = "Не удалось прочитать файлы",
        ["No OBJ files found"] = "OBJ файлы не найдены",
        ["2. FORMAT"] = "2. РЕЖИМ",
        ["Solid"] = "Заливка",
        ["Wire"] = "Каркас",
        ["Face"] = "Грани",
        ["Edges"] = "Рёбра",
        ["Scale"] = "Масштаб",
        ["Thick"] = "Толщина",
        ["3. MATERIAL"] = "3. МАТЕРИАЛ",
        ["4. COLOR MODE"] = "4. ЦВЕТ",
        ["Static"] = "Один",
        ["Rainbow"] = "Радуга",
        ["Multi"] = "Мульти",
        ["Gradient"] = "Градиент",
        ["Random"] = "Случайный",
        ["COLOR 1 (START)"] = "ЦВЕТ 1 (НАЧАЛО)",
        ["COLOR 2 (END)"] = "ЦВЕТ 2 (КОНЕЦ)",
        ["PRESETS"] = "ГОТОВЫЕ ЦВЕТА",
        ["ALPHA %"] = "ПРОЗР. %",
        ["MULTI GRADIENTS"] = "МУЛЬТИГРАДИЕНТЫ",
        ["DIRECTION: BOTTOM → TOP (Y)"] = "НАПРАВЛЕНИЕ: СНИЗУ ВВЕРХ (Y)",
        ["DIRECTION: LEFT → RIGHT (X)"] = "НАПРАВЛЕНИЕ: СЛЕВА НАПРАВО (X)",
        ["DIRECTION: FRONT → BACK (Z)"] = "НАПРАВЛЕНИЕ: СПЕРЕДИ НАЗАД (Z)",
        ["DIRECTION: CENTER → OUT"] = "НАПРАВЛЕНИЕ: ОТ ЦЕНТРА",
        ["DETAIL%"] = "ДЕТАЛИ%",
        ["LIMIT"] = "ЛИМИТ",
        ["off"] = "нет",
        ["SIZE X"] = "РАЗМЕР X",
        ["MIRROR X"] = "ЗЕРКАЛО X",
        ["MIRROR Y"] = "ЗЕРКАЛО Y",
        ["MIRROR Z"] = "ЗЕРКАЛО Z",
        ["Press PREVIEW to apply"] = "Нажмите ПРЕДПРОСМОТР",
        ["SEARCH"] = "ПОИСК",
        ["name / owner/repo / URL"] = "название / автор/репозиторий / ссылка",
        ["File functions unavailable!"] = "Работа с файлами недоступна!",
        ["Download failed or not an OBJ file"] = "Ошибка загрузки или это не OBJ",
        ["Repo not found or GitHub limit, try later"] = "Репозиторий не найден или лимит GitHub",
        ["No OBJ files in this repo"] = "В репозитории нет OBJ",
        ["Nothing found"] = "Ничего не найдено",
        ["6. OBJECT EDITOR"] = "6. РЕДАКТОР ОБЪЕКТОВ",
        ["Select OBJ sections and assign their block material"] = "Выберите части модели и назначьте блок",
        ["Create preview first"] = "Сначала сделайте предпросмотр",
        ["Showing selected objects"] = "Показаны выбранные объекты",
        ["All parts restored"] = "Все части возвращены",
        ["ONLY"] = "ТОЛЬКО",
        ["HIDE / UNHIDE"] = "СКРЫТЬ / ПОКАЗАТЬ",
        ["Select objects first"] = "Сначала выберите объекты",
        ["Hidden: not saved to .build"] = "Скрыто: не попадёт в .build",
        ["Objects visible again"] = "Объекты снова видны",
        ["DELETE OBJ"] = "УДАЛИТЬ ОБЪЕКТ",
        ["Press DELETE OBJ again to confirm"] = "Нажмите ещё раз для удаления",
        ["Selected objects deleted"] = "Выбранные объекты удалены",
        ["BLOCK FOR SELECTED"] = "БЛОК ДЛЯ ВЫБРАННЫХ",
        ["COLOR FOR SELECTED"] = "ЦВЕТ ДЛЯ ВЫБРАННЫХ",
        ["SHOW SELECTED"] = "ПОКАЗАТЬ ВЫБРАННЫЕ",
        ["SHOW ALL PARTS"] = "ПОКАЗАТЬ ВСЁ",
        ["Color applied"] = "Цвет применён",
        ["Color reset"] = "Цвет сброшен",
        ["SET ALPHA"] = "ПРОЗРАЧН.",
        ["RESET"] = "СБРОС",
        ["Color and alpha reset"] = "Цвет и прозрачность сброшены",
        ["AS COLOR 1 (sliders)"] = "КАК ЦВЕТ 1 (ползунки)",
        ["WHITE"] = "БЕЛЫЙ",
        ["GRAY"] = "СЕРЫЙ",
        ["BLACK"] = "ЧЁРНЫЙ",
        ["RED"] = "КРАСНЫЙ",
        ["ORANGE"] = "ОРАНЖЕВЫЙ",
        ["YELLOW"] = "ЖЁЛТЫЙ",
        ["GREEN"] = "ЗЕЛЁНЫЙ",
        ["CYAN"] = "ГОЛУБОЙ",
        ["BLUE"] = "СИНИЙ",
        ["PURPLE"] = "ФИОЛЕТОВЫЙ",
        ["PINK"] = "РОЗОВЫЙ",
        ["BROWN"] = "КОРИЧНЕВЫЙ",
        ["No OBJ faces found"] = "В OBJ нет граней",
        ["Preview updated"] = "Предпросмотр обновлён",
        ["Already working..."] = "Уже выполняется...",
        ["No Character!"] = "Нет персонажа!",
        ["Select an OBJ file!"] = "Выберите OBJ файл!",
        ["Scale > 0, Thick >"] = " 0.05=Масштаб > 0, толщина >= 0.05",
        ["Could not read OBJ file!"] = "Не удалось прочитать OBJ!",
        ["Stretch X/Y/Z must be > 0"] = "Размер X/Y/Z должен быть > 0",
        ["cancelled"] = "отменено",
        ["Cancelled"] = "Отменено",
        ["Save name..."] = "Имя сохранения...",
        ["Wait for preview..."] = "Дождитесь предпросмотра...",
        ["Zone not found!"] = "Зона не найдена!",
        ["Zone not found"] = "Зона не найдена",
        ["Create preview before saving!"] = "Сначала сделайте предпросмотр!",
        ["Enter a model name before saving!"] = "Введите имя модели!",
        ["Ready"] = "Готово",
        ["7. BUILD"] = "7. ПОСТРОЙКА",
        ["SOLID: PRECISE"] = "ЗАЛИВКА: ТОЧНАЯ",
        ["SOLID: FAST"] = "ЗАЛИВКА: БЫСТРАЯ",
        ["PREVIEW"] = "ПРЕДПРОСМОТР",
        ["SAVE .BUILD"] = "СОХРАНИТЬ .BUILD",
        ["DELETE"] = "УДАЛИТЬ",
        ["Cleared"] = "Очищено",
        ["8. MOVE MODEL"] = "8. ПЕРЕМЕЩЕНИЕ",
        ["STEP"] = "ШАГ",
        ["Preview first!"] = "Сначала предпросмотр!",
        ["Invalid STEP!"] = "Неверный шаг!",
        ["Model moved!"] = "Модель перемещена!",
        ["LEFT"] = "ВЛЕВО",
        ["RIGHT"] = "ВПРАВО",
        ["UP"] = "ВВЕРХ",
        ["DOWN"] = "ВНИЗ",
        ["BACK"] = "НАЗАД",
        ["FORWARD"] = "ВПЕРЁД",
        ["FWD"] = "ВПЕРЁД",
        ["9. ROTATE"] = "9. ПОВОРОТ",
        ["DEG"] = "ГРАД",
        ["Model rotated!"] = "Модель повёрнута!",
        ["Rotation reset"] = "Поворот сброшен",
        ["Invalid angle!"] = "Неверный угол!",
        ["Need Building, Scaling and Painting tools"] = "Нужны инструменты постройки, размера и краски",
        ["Blocks folder not found"] = "Папка блоков не найдена",
        ["Model is outside your zone: move it"] = "Модель вне вашей зоны: передвиньте",
        ["AUTO BUILD"] = "АВТОПОСТРОЙКА",
        ["STOP"] = "СТОП",
        ["CHECK BLOCKS"] = "ПРОВЕРИТЬ БЛОКИ",
        ["Nothing to restore"] = "Нечего возвращать",
        ["Restored"] = "Восстановлено",
        ["UNDO"] = "ОТМЕНА",
        ["REDO"] = "ПОВТОР",
        ["MODE: MOVE"] = "РЕЖИМ: ДВИЖЕНИЕ",
        ["MODE: ROTATE"] = "РЕЖИМ: ПОВОРОТ",
        ["MODE: SELECT"] = "РЕЖИМ: ВЫБОР",
        ["Select all"] = "Выбрать всё",
        ["TO ZONE"] = "В ЗОНУ",
        ["SPIN"] = "КРУТИТЬ",
        ["STOP SPIN"] = "НЕ КРУТИТЬ",
        ["Too many parts to spin (max 3000)"] = "Слишком много деталей для вращения (макс. 3000)",
        ["SETTINGS"] = "НАСТРОЙКИ",
        ["ON"] = "ВКЛ",
        ["OFF"] = "ВЫКЛ",
        ["AUTO"] = "АВТО",
        ["DEFAULT"] = "ПО УМОЛЧАНИЮ",
        ["THEMES"] = "ТЕМЫ",
        ["WINDOW SCALE"] = "МАСШТАБ ОКНА",
        ["TEXT SIZE"] = "РАЗМЕР ТЕКСТА",
        ["TRANSPARENCY"] = "ПРОЗРАЧНОСТЬ",
        ["CORNERS"] = "УГЛЫ",
        ["TOOL BUTTONS"] = "КНОПКИ ИНСТРУМЕНТА",
        ["FIRE BACKGROUND"] = "ОГОНЬ НА ФОНЕ",
        ["ANIMATIONS"] = "АНИМАЦИИ",
        ["LOCK WINDOW"] = "ЗАКРЕПИТЬ ОКНО",
        ["POPUP MESSAGES"] = "УВЕДОМЛЕНИЯ",
        ["LANGUAGE"] = "ЯЗЫК",
        ["Search theme..."] = "Поиск темы...",
        ["EDIT"] = "ИЗМЕНИТЬ",
        ["CONFIRM?"] = "ТОЧНО?",
        ["★ FAVORITES"] = "★ ИЗБРАННОЕ",
        ["SHOW ALL"] = "ПОКАЗАТЬ ВСЕ",
        ["RANDOM THEME"] = "СЛУЧАЙНАЯ",
        ["RESET THEME"] = "СБРОС ТЕМЫ",
        ["+ CREATE"] = "+ СОЗДАТЬ",
        ["CLOSE"] = "ЗАКРЫТЬ",
        ["THEME EDITOR"] = "РЕДАКТОР ТЕМЫ",
        ["Theme name"] = "Название темы",
        ["SAVE THEME"] = "СОХРАНИТЬ ТЕМУ",
        ["CANCEL"] = "ОТМЕНА",
        ["Background"] = "Фон",
        ["Panels"] = "Панели",
        ["Buttons"] = "Кнопки",
        ["Dark panels"] = "Тёмные панели",
        ["Input fields"] = "Поля ввода",
        ["Borders"] = "Границы",
        ["Slider tracks"] = "Дорожки ползунков",
        ["Accent"] = "Акцент",
        ["Second accent"] = "Второй акцент",
        ["Soft buttons"] = "Мягкие кнопки",
        ["Deep buttons"] = "Глубокие кнопки",
        ["Paint button"] = "Кнопка краски",
        ["Build button"] = "Кнопка постройки",
        ["Danger buttons"] = "Опасные кнопки",
        ["Text"] = "Текст",
        ["Muted text"] = "Приглушённый текст",
        ["Status"] = "Статус",
        ["Glow back"] = "Свечение сзади",
        ["Glow middle"] = "Свечение в центре",
        ["Glow front"] = "Свечение спереди",
    }
    local PATTERNS = {
        { "^Placed in zone%. Size: (.+)$", "Поставлено в зону. Размер: %1" },
        { "^Ready: (%d+) parts, (%d+) skipped, ([%d%.]+)s(.*)$", "Готово: %1 деталей, пропущено %2, %3 с%4" },
        { "^Over limit: (%d+) parts %(minimum reached%)$", "Выше лимита: %1 деталей (это минимум)" },
        { "^Limit: (%d+) > (%d+), try (%d+)$", "Лимит: %1 > %2, попытка %3" },
        { "^Building: (.+)$", "Постройка: %1" },
        { "^Built: (.+) blocks$", "Построено: %1 блоков" },
        { "^Stopped: (.+) blocks$", "Остановлено: %1 блоков" },
        { "^Not enough: (.+)$", "Не хватает: %1" },
        { "^Server does not place blocks, stopped at (%d+)$", "Сервер не ставит блоки, остановка на %1" },
        { "^Saved! Parts: (.+)$", "Сохранено! Деталей: %1" },
        { "^Downloading (.+)%.%.%.$", "Загрузка %1..." },
        { "^Downloaded: (.+)$", "Загружено: %1" },
        { "^Searching (.+)%.%.%.$", "Поиск в %1..." },
        { "^Computing: (.+)$", "Расчёт: %1" },
        { "^Spawning: (.+)$", "Создание: %1" },
        { "^Selected objects: (%d+)$", "Выбрано объектов: %1" },
        { "^Selected: (.+)$", "Выбрано: %1" },
        { "^Unselected: (.+)$", "Снято: %1" },
        { "^Object alpha: (.+)%% %(from ALPHA slider%)$", "Прозрачность объекта: %1%% (с ползунка)" },
        { "^Current: (.+)$", "Сейчас: %1" },
        { "^MATERIAL: (.+)$", "МАТЕРИАЛ: %1" },
        { "^BLOCK: (.+)$", "БЛОК: %1" },
        { "^%[FILE%] (.+)$", "[ФАЙЛ] %1" },
        { "^%[WEB%] (.+)$", "[СЕТЬ] %1" },
    }
    local function translate(text)
        local exact = RU[text]
        if exact then return exact end
        local title, value = text:match("^([^:]+):  (.*)$")
        if title and RU[title] then return RU[title] .. ":  " .. (RU[value] or value) end
        local mark, role, hex = text:match("^(.-)([%a][%a ]-)   (#%x+)$")
        if role and RU[role] then return mark .. RU[role] .. "   " .. hex end
        local rest = text:match("^Error: (.*)$")
        if rest then return "Ошибка: " .. translate(rest) end
        if text:find("(hidden) ", 1, true) then return (text:gsub("%(hidden%) ", "(скрыт) ", 1)) end
        for _, p in ipairs(PATTERNS) do
            local out, n = text:gsub(p[1], p[2])
            if n > 0 then return out end
        end
        return text
    end

    local source, shown = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
    local hooked = setmetatable({}, { __mode = "k" })

    local function localize(o)
        local prop = o:IsA("TextBox") and "PlaceholderText" or (o:IsA("TextLabel") or o:IsA("TextButton")) and "Text" or nil
        if not prop then return end
        local function update()
            local now = o[prop]
            if now ~= shown[o] then source[o] = now end
            local original = source[o]
            local result = cfg.lang == "ru" and translate(original) or original
            shown[o] = result
            if result ~= now then
                if result ~= original and prop == "Text" then o.TextWrapped = true end
                o[prop] = result
            end
        end
        if not hooked[o] then
            hooked[o] = true
            o:GetPropertyChangedSignal(prop):Connect(function()
                if o[prop] ~= shown[o] then update() end
            end)
        end
        update()
    end

    local function setLanguage()
        for _, o in ipairs(ScreenGui:GetDescendants()) do localize(o) end
    end

    local function apply()
        Neon.anim = cfg.anim
        local palette = paletteOf(cfg.theme)
        if not palette then cfg.theme, palette = "Neon", paletteOf("Neon") end
        setPalette(palette, true)
        refreshModes()
        Main.Draggable = not cfg.lock
        local fire = Main:FindFirstChild("Fire")
        if fire then fire.Visible = cfg.fire end
        for _, o in ipairs(ScreenGui:GetDescendants()) do style(o) end
        local pad = ScreenGui:FindFirstChild("Pad")
        if pad then
            local zoom = pad:FindFirstChildOfClass("UIScale") or new("UIScale", {}, pad)
            zoom.Scale = cfg.pad
            pad.Position = UDim2.new(1, -176 * cfg.pad, 0.5, -44)
        end
        if cfg.scale > 0 then
            autoScale = false
            setUIScale(cfg.scale)
        else
            autoScale = true
            fitUI()
        end
        setLanguage()
    end
    local function save()
        if writefile then pcall(writefile, FILE, HttpService:JSONEncode(cfg)) end
    end
    local panel = frame(Main, UDim2.fromOffset(8, 54), UDim2.new(1, -16, 1, -62), Neon.bg)
    panel.Visible, panel.ZIndex, panel.Active = false, 2000, true
    label(panel, "SETTINGS", UDim2.fromOffset(16, 8), UDim2.fromOffset(200, 22), 14)
    local rows = {}
    local count = {}
    local function option(title, nextValue, text, parent)
        parent = parent or panel
        local i = count[parent] or 0
        count[parent] = i + 1
        local col, row = i % 2, i // 2
        local b
        b = button(parent, "", UDim2.new(col * 0.5, 12, 0, 40 + row * 46), UDim2.new(0.5, -24, 0, 38), nil, function()
            nextValue()
            apply()
            save()
            for _, refresh in ipairs(rows) do refresh() end
        end)
        b.TextSize = 11
        table.insert(rows, function() b.Text = title .. ":  " .. text() end)
    end
    local function cycle(key, list)
        return function()
            local index = table.find(list, cfg[key]) or 1
            cfg[key] = list[index % #list + 1]
        end
    end
    local function toggle(key)
        return function() cfg[key] = not cfg[key] end
    end
    local function onOff(key)
        return function() return cfg[key] and "ON" or "OFF" end
    end
    option("WINDOW SCALE", cycle("scale", { 0, 0.6, 0.75, 0.9, 1, 1.15, 1.3 }),
        function() return cfg.scale == 0 and "AUTO" or math.floor(cfg.scale * 100 + 0.5) .. "%" end)
    option("TEXT SIZE", cycle("text", { 1, 1.15, 1.3 }), function() return math.floor(cfg.text * 100 + 0.5) .. "%" end)
    option("TRANSPARENCY", cycle("alpha", { 0, 15, 30, 50 }), function() return cfg.alpha .. "%" end)
    option("CORNERS", cycle("round", { 0, 6, 12 }), function() return tostring(cfg.round) end)
    option("TOOL BUTTONS", cycle("pad", { 1, 1.25, 1.5 }), function() return math.floor(cfg.pad * 100) .. "%" end)
    option("FIRE BACKGROUND", toggle("fire"), onOff("fire"))
    option("ANIMATIONS", toggle("anim"), onOff("anim"))
    option("LOCK WINDOW", toggle("lock"), onOff("lock"))
    option("POPUP MESSAGES", toggle("toast"), onOff("toast"))
    option("RESET", function() cfg = table.clone(defaults) end, function() return "DEFAULT" end)
    option("THEMES", function()
        task.defer(function()
            panel.Visible, gallery.Visible = false, true
            refresh()
        end)
    end, function() return cfg.theme end)
    option("LANGUAGE", function() cfg.lang = cfg.lang == "en" and "ru" or "en" end,
        function() return cfg.lang == "ru" and "Русский" or "English" end)
    button(Header, "⚙", UDim2.new(1, -80, 0, 9), UDim2.fromOffset(22, 22), nil, function()
        if editor.Visible then
            editor.Visible = false
            choose(before)
        end
        gallery.Visible = false
        panel.Visible = not panel.Visible
        for _, update in ipairs(rows) do update() end
    end).TextSize = 14
    local toast = label(ScreenGui, "", UDim2.new(0.5, -170, 0, 52), UDim2.fromOffset(340, 30), 11)
    toast.BackgroundColor3, toast.BackgroundTransparency, toast.Visible = Neon.panel, 0.1, false
    toast.TextXAlignment, toast.TextWrapped = Enum.TextXAlignment.Center, true
    corner(toast, 8)
    local shown = 0
    connect(Status:GetPropertyChangedSignal("Text"), function()
        if not cfg.toast or Main.Visible then return end
        shown += 1
        local mine = shown
        toast.Text, toast.Visible = Status.Text, true
        task.delay(3, function()
            if mine == shown then toast.Visible = false end
        end)
    end)
    connect(ScreenGui.DescendantAdded, function(o)
        task.defer(function()
            style(o)
            shadeButton(o)
            localize(o)
        end)
    end)
    apply()
    for _, refresh in ipairs(rows) do refresh() end
end
do
    local target = uiScale.Scale
    uiScale.Scale = 0
    TweenService:Create(uiScale, TweenInfo.new(0.35, Enum.EasingStyle.Back), { Scale = target }):Play()
end
print("[BALKON] Loaded")
