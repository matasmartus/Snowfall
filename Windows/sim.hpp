// Snowfall simulation: a C++ port of Sources/Sim.swift, Toys.swift and Fight.swift.
// Units are 96-dpi points, y pointing down.
#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <functional>
#include <map>
#include <memory>
#include <optional>
#include <random>
#include <set>
#include <vector>

struct V2 { float x = 0, y = 0; };
struct Rect {
    float x0 = 0, y0 = 0, x1 = 0, y1 = 0;
    float w() const { return x1 - x0; }
    float h() const { return y1 - y0; }
    bool has(float x, float y) const { return x >= x0 && x < x1 && y >= y0 && y < y1; }
    bool operator==(const Rect& o) const { return x0 == o.x0 && y0 == o.y0 && x1 == o.x1 && y1 == o.y1; }
};
struct ScreenInfo { uint32_t id; Rect frame; float top; };
struct WindowInfo { uint32_t id; Rect frame; };

inline std::mt19937& rng() { static std::mt19937 g{std::random_device{}()}; return g; }
inline float rnd(float a, float b) { return std::uniform_real_distribution<float>(a, b)(rng()); }
inline float clampf(float v, float a, float b) { return std::max(a, std::min(b, v)); }

inline float hash01(int64_t n) {
    uint64_t x = (uint64_t)n + 0x9E3779B97F4A7C15ull;
    x = (x ^ (x >> 30)) * 0xBF58476D1CE4E5B9ull;
    x = (x ^ (x >> 27)) * 0x94D049BB133111EBull;
    return float((x ^ (x >> 31)) & 0xFFFFFF) / float(0xFFFFFF);
}
inline float smoothNoise(float x) {
    float i = std::floor(x), f = x - i, u = f * f * (3 - 2 * f);
    return hash01((int64_t)i) * (1 - u) + hash01((int64_t)i + 1) * u;
}

struct Pile {
    static constexpr float col = 4;
    static inline float corner = 8;          // window corner radius on this version of Windows
    uint32_t id; bool ground; Rect frame;
    float headroom = 1000; bool visible = true;
    std::vector<float> h;

    Pile(uint32_t i, Rect f, bool g) : id(i), ground(g), frame(f), h(std::max(2, int(f.w() / col) + 1), 0.f) {}
    int n() const { return (int)h.size(); }
    float baseY() const { return ground ? frame.y1 : frame.y0; }
    float maxHeight() const { return *std::max_element(h.begin(), h.end()); }
    float total() const { float s = 0; for (float v : h) s += v; return s * col; }
    float limit(int i) const {
        float cap = (ground ? 170.f : 95.f) * (0.72f + 0.28f * smoothNoise(i * 0.035f + float(id % 89) * 1.7f));
        if (ground) return cap;
        return std::min(cap, 3 + std::min(i, n() - 1 - i) * col * 1.3f);
    }
    float x(int i) const { return std::min(frame.x0 + i * col, frame.x1); }
    int index(float px) const {              // -1 when outside
        if (px < frame.x0 || px > frame.x1) return -1;
        return std::min(n() - 1, std::max(0, (int)std::lround((px - frame.x0) / col)));
    }
    struct Span { float top, bottom; };
    Span span(int i) const {
        float v = h[i];
        if (ground) return {baseY() - v, baseY()};
        float k = smoothNoise(i * 0.11f + float(id % 97) * 3.1f);
        float hang = v * (0.10f + 0.16f * k);
        float up = std::min(v - hang, std::max(0.f, headroom));
        float down = (v - up) * (up < v - hang ? 0.82f + 0.36f * k : 1);
        float r = corner, d = std::min(i, n() - 1 - i) * col;
        float drop = d < r ? r - std::sqrt(r * r - (r - d) * (r - d)) : 0;
        return {baseY() + drop - up, baseY() + drop + down};
    }
    void update(Rect f) {
        if (std::fabs(f.w() - frame.w()) > 0.5f) {
            int m = std::max(2, int(f.w() / col) + 1);
            bool leftMoved = std::fabs(f.x0 - frame.x0) > 0.5f && std::fabs(f.x1 - frame.x1) < 1.5f;
            int shift = leftMoved ? m - n() : 0;
            std::vector<float> out(m, 0.f);
            for (int i = 0; i < m; i++) if (i - shift >= 0 && i - shift < n()) out[i] = h[i - shift];
            h.swap(out);
        }
        frame = f;
        for (int i = 0; i < n(); i++) h[i] = std::min(h[i], limit(i));
    }
    void settle(float dt) {
        float maxStep = col * 1.1f, k = std::min(0.2f, dt * 0.5f);
        for (int i = 0; i + 1 < n(); i++) {
            float d = h[i] - h[i + 1], m = d * k;
            if (std::fabs(d) > maxStep) m += (d - (d > 0 ? maxStep : -maxStep)) * 0.25f;
            h[i] -= m; h[i + 1] += m;
        }
        for (int i = 0; i < n(); i++) h[i] = clampf(h[i], 0, limit(i));
    }
    float add(float area, int i, int spread) {   // returns what did not fit
        float weight = float((spread + 1) * (spread + 1)), lost = 0;
        for (int o = -spread; o <= spread; o++) {
            float part = area * (spread + 1 - std::abs(o)) / weight;
            int j = i + o;
            if (j < 0 || j >= n()) { lost += part; continue; }
            float room = std::max(0.f, limit(j) - h[j]) * col;
            h[j] += std::min(room, part) / col;
            lost += std::max(0.f, part - room);
        }
        return lost;
    }
};

struct Flake { float x, y, speed, size, phase, sway, vx = 0; int screen = 0; };
struct Clump {
    float x, y, vx, vy, area, life; uint32_t source; bool melts;
    float radius() const { return clampf(std::sqrt(area / 3.14159f), 1.3f, 6.5f); }
};
struct Missile { float x, y, vx, vy, r; int owner; float age = 0; };

struct Stack {
    float x, y; std::vector<float> radii;
    float vx = 0, vy = 0, angle = 0;
    uint32_t surface = 0;                    // 0 while held or falling
    bool held = false;
    float wobble = 0;
    std::vector<float> target;
    int id = next();
    float cool = 1.5f, throwing = 0, hop = 0, hopV = 0;
    std::optional<V2> foe;

    Stack(float px, float py, std::vector<float> r, bool hold = false) : x(px), y(py), radii(std::move(r)), held(hold) {}
    static int next() { static int c = 0; return ++c; }
    bool snowman() const { return radii.size() == 3; }
    std::vector<float> centers() const {
        std::vector<float> out; float cy = y - hop - radii[0];
        for (size_t i = 0; i < radii.size(); i++) { if (i) cy -= (radii[i - 1] + radii[i]) * 0.84f; out.push_back(cy); }
        return out;
    }
    float topY() const { return centers().back() - radii.back(); }
    V2 hand(float tx) const { return {x + (tx < x ? -1 : 1) * radii[1] * 1.55f, centers()[1] - radii[1] * 1.25f}; }
};

struct Plow {
    float x = 0, y = 0, dir = 1, vy = 0; uint32_t surface = 0; Rect screen; float age = 0, travelled = 0;
    static constexpr float speed = 125, half = 84, height = 84;
};

struct Intensity { const wchar_t* title; float density, deposit, fall, wind; };
inline const Intensity kIntensity[3] = {{L"Gentle", 0.6f, 18, 48, 6}, {L"Steady", 1.2f, 26, 65, 12}, {L"Blizzard", 3.2f, 34, 130, 60}};

class Sim {
public:
    static constexpr float maxBall = 36, missileG = 700;
    std::vector<ScreenInfo> screens;
    std::vector<WindowInfo> windows;         // front to back
    std::map<uint32_t, std::unique_ptr<Pile>> piles;
    std::vector<std::unique_ptr<Pile>> grounds;
    std::vector<Flake> flakes; std::vector<Clump> clumps; std::vector<Stack> stacks; std::vector<Missile> missiles;
    std::optional<Plow> plow;
    bool plowVisits = true; float plowIn = 200;
    std::optional<V2> cursor; V2 cursorV; float grip = 0;
    int intensity = 1; bool snowing = true; float rate = 1, time = 0;

    using Exists = std::function<bool(uint32_t)>;

    void setScreens(std::vector<ScreenInfo> s) {
        screens = std::move(s);
        auto old = std::move(grounds); grounds.clear();
        for (auto& i : screens) {
            uint32_t id = i.id | 0x80000000u;
            std::unique_ptr<Pile> g;
            for (auto& o : old) if (o && o->id == id) { g = std::move(o); g->update(i.frame); break; }
            if (!g) g = std::make_unique<Pile>(id, i.frame, true);
            grounds.push_back(std::move(g));
        }
        flakes.clear();
    }

    void sync(const std::vector<WindowInfo>& list, float dt, const Exists& stillExists) {
        windows = list;
        std::set<uint32_t> ids;
        for (auto& w : list) {
            ids.insert(w.id);
            float head = w.frame.y0 - screenTop(w.frame);
            auto& p = piles[w.id];
            if (p) {
                float moved = std::hypot(w.frame.x0 - p->frame.x0, w.frame.y0 - p->frame.y0);
                bool resized = std::fabs(w.frame.w() - p->frame.w()) > 0.5f;
                if (p->visible && !resized && dt > 0 && moved / dt > 1600 && moved < 700) shed(*p, 0.05f);
                p->visible = true;
                if (!(p->frame == w.frame)) p->update(w.frame);
            } else p = std::make_unique<Pile>(w.id, w.frame, false);
            p->headroom = head;
        }
        for (auto it = piles.begin(); it != piles.end();) {
            Pile& p = *it->second;
            if (!ids.count(it->first) && p.visible) {
                p.visible = false;
                if (!stillExists(it->first)) { shed(p, 1); it = piles.erase(it); continue; }
            }
            ++it;
        }
    }
    void prune(const Exists& exists) {
        for (auto it = piles.begin(); it != piles.end();) {
            if (!it->second->visible && !exists(it->first)) {
                uint32_t id = it->first;
                stacks.erase(std::remove_if(stacks.begin(), stacks.end(), [&](const Stack& s) { return s.surface == id; }), stacks.end());
                it = piles.erase(it);
            } else ++it;
        }
    }
    void clearAll() {
        burstAll(); missiles.clear();
        for (auto& kv : piles) { if (kv.second->visible) shed(*kv.second, 1); std::fill(kv.second->h.begin(), kv.second->h.end(), 0.f); }
        for (auto& g : grounds) std::fill(g->h.begin(), g->h.end(), 0.f);
        for (auto& c : clumps) { c.melts = true; c.life = std::min(c.life, 1.f); }
    }
    bool covered(float x, float y, const Pile& p) const {
        if (p.ground) return false;
        for (auto& w : windows) { if (w.id == p.id) return false; if (w.frame.has(x, y)) return true; }
        return false;
    }
    std::vector<Pile*> surfaces() const {
        std::vector<Pile*> out;
        for (auto& w : windows) { auto it = piles.find(w.id); if (it != piles.end()) out.push_back(it->second.get()); }
        for (auto& g : grounds) out.push_back(g.get());
        return out;
    }
    Pile* pile(uint32_t id) const {
        for (auto& g : grounds) if (g->id == id) return g.get();
        auto it = piles.find(id); return it == piles.end() ? nullptr : it->second.get();
    }
    void step(float dt) {
        time += dt;
        auto s = surfaces();
        stepFlakes(dt, s); stepClumps(dt, s); stepStacks(dt, s); stepFight(dt, s); stepPlow(dt, s);
        for (Pile* p : s) if (p->maxHeight() > 0) p->settle(dt);
    }

    // ---- scraping ----
    bool scrape(V2 a, V2 b, float hw, float bh) {
        float dist = std::hypot(b.x - a.x, b.y - a.y);
        int steps = std::max(1, int(dist / Pile::col));
        float dir = b.x > a.x + 0.2f ? 1 : (b.x < a.x - 0.2f ? -1 : 0), push = std::min(420.f, dist * 14);
        bool hit = false;
        auto surf = surfaces();
        for (int s = 1; s <= steps; s++) {
            float t = float(s) / steps, x = a.x + (b.x - a.x) * t, y = a.y + (b.y - a.y) * t;
            for (Pile* p : surf) {
                int lo, hi; if (!columns(*p, x - hw, x + hw, lo, hi)) continue;
                float taken = 0, top = 1e9f;
                for (int i = lo; i <= hi; i++) {
                    if (p->h[i] <= 0) continue;
                    auto sp = p->span(i);
                    if (sp.top - 8 > y || sp.bottom + 8 < y - bh || covered(p->x(i), p->frame.y0 + 1, *p)) continue;
                    top = std::min(top, sp.top); taken += p->h[i] * Pile::col; p->h[i] = 0;
                }
                if (taken <= 0) continue;
                hit = true;
                bulldoze(*p, taken, lo, hi, dir, x + dir * hw, top, y, push);
            }
            if (smash(x, y, hw, bh)) hit = true;
        }
        return hit;
    }

    // ---- snowballs ----
    bool canGrab(V2 q, bool force) const {
        int s, b; if (ballHit(q, s, b)) return true;
        for (Pile* p : surfaces()) {
            int i = p->index(q.x); if (i < 0 || p->h[i] <= 6) continue;
            auto sp = p->span(i);
            if (q.y < sp.top - 2 || q.y > sp.bottom + 2 || covered(q.x, q.y, *p)) continue;
            if (force) return true;
            if (p->ground) { bool over = false; for (auto& w : windows) over |= w.frame.has(q.x, q.y); if (!over) return true; }
            else if (q.y < p->frame.y0) return true;
        }
        return false;
    }
    void grab(V2 q) {
        release(); grip = 0;
        int i, b;
        if (ballHit(q, i, b)) {
            Stack& s = stacks[i];
            if (!s.snowman() && s.radii.size() > 1 && b == (int)s.radii.size() - 1) {
                float r = s.radii.back(); s.radii.pop_back();
                stacks.push_back(Stack(q.x, q.y + r, {r}, true));
            } else {
                Stack m = s; stacks.erase(stacks.begin() + i);
                grip = m.y - q.y - m.radii[0];
                m.held = true; m.surface = 0; m.vx = m.vy = 0; m.hop = m.hopV = 0; m.foe.reset();
                stacks.push_back(m);
            }
        } else stacks.push_back(Stack(q.x, q.y + 6, {6}, true));
    }
    void release() {
        int i = heldIndex(); if (i < 0) return;
        Stack s = stacks[i];
        s.held = false; s.vx = clampf(cursorV.x, -900, 900); s.vy = clampf(cursorV.y, -900, 900);
        if (s.radii.size() == 1 && s.radii[0] < 8) { stacks.erase(stacks.begin() + i); burst(s); return; }
        float r = s.radii[0], cy = s.y - r;
        for (Pile* p : surfaces()) {
            int k = p->index(s.x); if (k < 0 || !fits(s, *p) || covered(s.x, p->frame.y0 + 1, *p)) continue;
            if (s.y >= p->span(k).top - 1 && cy < p->baseY() + r && s.vy > -250) {
                if (stackTarget(s, i) < 0) { s.surface = p->id; s.vy = 0; s.vx *= 0.5f; }
                break;
            }
        }
        stacks[i] = s;
    }
    void moveCursor(V2 q, float dt) {
        if (!cursor || dt <= 0) { cursor = q; return; }
        V2 old = *cursor, d{q.x - old.x, q.y - old.y};
        float dist = std::hypot(d.x, d.y), k = std::min(1.f, dt * 18);
        cursorV.x += (d.x / dt - cursorV.x) * k; cursorV.y += (d.y / dt - cursorV.y) * k;
        cursor = q;
        int held = heldIndex();
        if (held >= 0) {
            int steps = std::max(1, int(dist / 5));
            for (int s = 1; s <= steps; s++) { float t = float(s) / steps; roll(held, {old.x + d.x * t, old.y + d.y * t}); }
            return;
        }
        if (dist <= 0.5f || dist >= 600) return;
        int steps = std::max(1, int(dist / 8));
        auto surf = surfaces();
        for (int s = 1; s <= steps; s++) {
            float t = float(s) / steps; V2 a{old.x + d.x * t, old.y + d.y * t};
            for (Pile* p : surf) {
                int c = p->index(a.x); if (c < 0 || p->h[c] <= 1) continue;
                auto sp = p->span(c);
                if (a.y <= sp.top - 6 || a.y >= sp.bottom + 4 || covered(a.x, a.y, *p)) continue;
                float taken = 0;
                for (int j = std::max(0, c - 2); j <= std::min(p->n() - 1, c + 2); j++) { float v = std::min(p->h[j], 0.35f); p->h[j] -= v; taken += v * Pile::col; }
                if (rnd(0, 1) < 0.6f)
                    emit(std::max(5.f, taken), a.x + rnd(-6, 6), std::max(sp.top, a.y - 6), cursorV.x * 0.15f + rnd(-40, 40),
                         rnd(0, 40), p->id, true);
                break;
            }
        }
    }
    void burstAll() { for (auto& s : stacks) burst(s); stacks.clear(); }

    // ---- snowplow ----
    bool sendPlow(float minDepth = 0) {
        if (plow) return false;
        float best = 0;
        for (Pile* p : surfaces()) {
            if (p->maxHeight() < minDepth * (p->ground ? 1.8f : 1) || (!p->ground && p->frame.w() <= 200)) continue;
            const ScreenInfo* sc = nullptr;
            for (auto& s : screens) if (s.frame.has((p->frame.x0 + p->frame.x1) / 2, p->baseY() - (p->ground ? 1 : 0))) { sc = &s; break; }
            if (!sc) continue;
            float score = 1;
            for (int i = 0; i < p->n(); i += 4) if (!covered(p->x(i), p->frame.y0 + 1, *p)) score += p->h[i];
            if (p->ground) score *= 0.4f;
            float first = rnd(0, 1) < 0.5f ? 1.f : -1.f;
            for (float dir : {first, -first}) {
                float edge = dir > 0 ? p->frame.x0 : p->frame.x1;
                bool side = dir > 0 ? edge < sc->frame.x0 + 70 : edge > sc->frame.x1 - 70;
                Plow c; c.dir = dir; c.screen = sc->frame;
                if (side) { c.x = (dir > 0 ? sc->frame.x0 : sc->frame.x1) - dir * 100; c.y = driveY(*p); c.surface = p->id; }
                else { c.x = edge + dir * 74; c.y = sc->frame.y0 - 20; if (covered(c.x, p->frame.y0 + 1, *p)) continue; }
                if (score > best) { best = score; plow = c; }
                break;
            }
        }
        return plow.has_value();
    }

private:
    float spill = 0;

    float screenTop(const Rect& f) const {
        for (auto& s : screens) if (s.frame.has((f.x0 + f.x1) / 2, f.y0 + 1)) return s.top;
        return screens.empty() ? 0 : screens[0].top;
    }
    static bool columns(const Pile& p, float a, float b, int& lo, int& hi) {
        if (b < p.frame.x0 || a > p.frame.x1) return false;
        lo = std::max(0, int((a - p.frame.x0) / Pile::col)); hi = std::min(p.n() - 1, int((b - p.frame.x0) / Pile::col));
        return lo <= hi;
    }
    void emit(float area, float x, float y, float vx, float vy, uint32_t source, bool melts) {
        if (clumps.size() < 900) clumps.push_back({x, y, vx, vy, area, melts ? rnd(0.4f, 0.9f) : 4.f, source, melts});
    }
    void shed(Pile& p, float fraction) {
        for (int i = 0; i < p.n(); i += 3) {
            float a = 0, y = p.span(i).top;
            for (int j = i; j < std::min(i + 3, p.n()); j++) { a += p.h[j] * fraction * Pile::col; p.h[j] *= 1 - fraction; }
            if (a > 1) emit(a, p.x(i), y, rnd(-25, 25), rnd(-20, 40), p.id, false);
        }
    }
    void bulldoze(Pile& p, float taken, int lo, int hi, float dir, float x, float top, float bottom, float push) {
        float loose = taken;
        if (dir != 0) { float pushed = taken * 0.93f; loose = taken - pushed + p.add(pushed, dir > 0 ? hi + 5 : lo - 5, 4); }
        spill += loose;
        while (spill > 22) {
            float part = std::min(spill, rnd(22, 75)); spill -= part;
            emit(part, x + rnd(-8, 8), std::min(top, bottom) + rnd(0, 12), dir * push * rnd(0.3f, 1) + rnd(-50, 50), rnd(-230, -40), p.id, p.ground);
        }
    }

    Flake spawn(int si) {
        const Rect& s = screens[si].frame; const Intensity& k = kIntensity[intensity];
        float size = rnd(1.1f, 3.1f);
        Flake f{rnd(s.x0, s.x1), s.y0 - rnd(5, 60), k.fall * (0.55f + size * 0.28f) * rnd(0.85f, 1.15f), size, rnd(0, 6.28f), rnd(0.6f, 1.8f)};
        f.screen = si; return f;
    }
    void stepFlakes(float dt, const std::vector<Pile*>& surf) {
        const Intensity& in = kIntensity[intensity];
        std::vector<int> have(screens.size(), 0), want(screens.size(), 0);
        for (auto& f : flakes) have[f.screen]++;
        for (size_t s = 0; s < screens.size(); s++) {
            want[s] = snowing ? int(screens[s].frame.w() * screens[s].frame.h() / 10000 * in.density) : 0;
            int n = std::min(std::max(1, int(want[s] * dt / 8)), want[s] - have[s]);
            for (int i = 0; i < n; i++) { flakes.push_back(spawn((int)s)); have[s]++; }
        }
        float gust = in.wind * (0.6f + 0.7f * std::sin(time * 0.23f) + 0.3f * std::sin(time * 0.71f));
        float cv = std::min(1200.f, std::hypot(cursorV.x, cursorV.y)), calm = 1 - std::min(1.f, 1.8f * dt);
        for (size_t i = 0; i < flakes.size();) {
            Flake& f = flakes[i]; const Rect& s = screens[f.screen].frame; float py = f.y;
            if (cursor && cv > 30) {
                float dx = f.x - cursor->x, dy = f.y - cursor->y, d2 = dx * dx + dy * dy;
                if (d2 < 8100) {
                    float d = std::max(6.f, std::sqrt(d2)), k = (1 - d / 90) * cv * 5 * dt;
                    f.vx += (dx / d * 0.7f + cursorV.x / cv * 0.5f) * k;   // only sideways: they never stop falling
                    f.vx = clampf(f.vx, -160, 160);
                }
            }
            f.vx *= calm;
            f.y += f.speed * dt;
            f.x += (f.vx + gust * f.size / 2 + std::sin(time * f.sway + f.phase) * 14) * dt;
            if (f.x < s.x0 - 10) f.x += s.w() + 20;
            if (f.x > s.x1 + 10) f.x -= s.w() + 20;
            bool landed = f.y > s.y1 + 5;
            for (Pile* p : surf) {
                int c = p->index(f.x); if (c < 0) continue;
                float top = p->span(c).top;
                if (!(py < top && f.y >= top)) continue;
                if (!p->ground && rnd(0, 1) > 0.45f) continue;
                if (covered(f.x, p->frame.y0 + 1, *p)) continue;
                float room = std::max(0.f, 1 - p->h[c] / p->limit(c));
                p->add(in.deposit * (p->ground ? 0.5f : 0.8f) * rate * f.size / 2 * std::min(1.f, 0.25f + room), c, 4);
                landed = true; break;
            }
            if (!landed) { i++; continue; }
            int si = f.screen;
            if (snowing && have[si] <= want[si]) { f = spawn(si); i++; }
            else { have[si]--; flakes[i] = flakes.back(); flakes.pop_back(); }
        }
    }
    void stepClumps(float dt, const std::vector<Pile*>& surf) {
        for (size_t i = 0; i < clumps.size();) {
            Clump& c = clumps[i]; float py = c.y;
            c.vy += 950 * dt; c.vx *= 1 - std::min(1.f, 1.2f * dt);
            c.x += c.vx * dt; c.y += c.vy * dt; c.life -= dt;
            bool dead = c.life <= 0;
            if (!dead && !c.melts && c.vy > 0) for (Pile* p : surf) {
                if (p->id == c.source) continue;
                int k = p->index(c.x); if (k < 0) continue;
                float top = p->span(k).top;
                if (!(py < top && c.y >= top) || covered(c.x, p->frame.y0 + 1, *p)) continue;
                p->add(c.area * 0.4f, k, 3); dead = true; break;
            }
            if (dead) { clumps[i] = clumps.back(); clumps.pop_back(); } else i++;
        }
    }

    // ---- snowball helpers ----
    int heldIndex() const { for (int i = (int)stacks.size() - 1; i >= 0; i--) if (stacks[i].held) return i; return -1; }
    bool shown(uint32_t id) const { Pile* p = id ? pile(id) : nullptr; return p && p->visible; }
    bool fits(const Stack& s, const Pile& p) const { return p.ground || p.headroom >= s.radii[0] * 2; }
    bool ballHit(V2 q, int& si, int& bi) const {
        for (int i = (int)stacks.size() - 1; i >= 0; i--) {
            const Stack& s = stacks[i];
            if (s.surface) { Pile* p = pile(s.surface); if (!p || !p->visible || covered(q.x, q.y, *p)) continue; }
            auto cy = s.centers();
            for (int b = (int)cy.size() - 1; b >= 0; b--) if (std::hypot(q.x - s.x, q.y - cy[b]) <= s.radii[b] + 2) { si = i; bi = b; return true; }
        }
        return false;
    }
    void burst(const Stack& s) {
        auto cy = s.centers();
        for (size_t b = 0; b < cy.size(); b++) {
            float r = s.radii[b]; int n = std::max(3, int(r * r / 28));
            for (int i = 0; i < n; i++) {
                float a = rnd(0, 6.28f), d = r * rnd(0, 0.9f);
                emit(rnd(14, 50), s.x + std::cos(a) * d, cy[b] + std::sin(a) * d, std::cos(a) * 120 + s.vx * 0.3f, std::sin(a) * 120 - 60, 0, true);
            }
        }
    }
    bool smash(float x, float y, float hw, float bh) {
        bool hit = false;
        for (int i = (int)stacks.size() - 1; i >= 0; i--) {
            const Stack& s = stacks[i]; if (s.held) continue;
            if (s.surface) { Pile* p = pile(s.surface); if (!p || !p->visible || covered(s.x, s.y - s.radii[0], *p)) continue; }
            auto cy = s.centers(); bool touch = false;
            for (size_t b = 0; b < cy.size(); b++) { float r = s.radii[b]; touch |= std::fabs(s.x - x) < hw + r * 0.7f && cy[b] + r > y - bh && cy[b] - r < y; }
            if (touch) { Stack m = s; stacks.erase(stacks.begin() + i); burst(m); hit = true; }
        }
        return hit;
    }
    void roll(int i, V2 q) {
        Stack& s = stacks[i]; float r = s.radii[0];
        s.angle += (q.x - s.x) / std::max(8.f, r);
        s.x = q.x; s.y = q.y + r + grip;
        if (s.radii.size() != 1 || r >= maxBall) return;
        float cy = s.y - r, gained = 0;
        for (Pile* p : surfaces()) {
            int lo, hi; if (!columns(*p, s.x - r, s.x + r, lo, hi)) continue;
            for (int c = lo; c <= hi; c++) {
                if (p->h[c] <= 0.5f) continue;
                float dx = p->x(c) - s.x, half = std::sqrt(std::max(0.f, r * r - dx * dx)) + 3;
                auto sp = p->span(c);
                float overlap = std::min(sp.bottom, cy + half) - std::max(sp.top, cy - half);
                if (overlap <= 0 || covered(p->x(c), p->frame.y0 + 1, *p)) continue;
                float t = std::min(p->h[c], overlap * 0.35f); p->h[c] -= t; gained += t * Pile::col;
            }
        }
        s.radii[0] = std::min(maxBall, std::sqrt(r * r + gained * 0.3f / 3.14159f));
        s.y = q.y + s.radii[0];
    }
    int stackTarget(const Stack& s, int skip) const {
        if (s.radii.size() != 1) return -1;
        float r = s.radii[0], cy = s.y - r;
        for (int j = 0; j < (int)stacks.size(); j++) {
            const Stack& t = stacks[j];
            if (j == skip || !shown(t.surface) || t.radii.size() >= 3) continue;
            if (std::fabs(t.x - s.x) < std::max(r, t.radii.back()) * 0.85f + 6 && cy < t.centers().back() && s.y >= t.topY() - 1) return j;
        }
        return -1;
    }
    void stepStacks(float dt, const std::vector<Pile*>& surf) {
        std::vector<std::pair<int, int>> merges; std::set<int> gone, smashed;
        float low = 0; for (auto& s : screens) low = std::max(low, s.frame.y1);
        for (int i = 0; i < (int)stacks.size(); i++) {
            Stack& s = stacks[i];
            s.wobble *= 1 - std::min(1.f, dt * 2.5f);
            for (size_t k = 0; k < s.target.size(); k++) s.radii[k] += (s.target[k] - s.radii[k]) * std::min(1.f, dt * 7);
            if (s.held) continue;
            if (s.surface) {
                Pile* p = pile(s.surface);
                if (!p) { s.surface = 0; continue; }
                if (!p->visible) continue;
                if (s.vx != 0) {
                    s.x += s.vx * dt; s.angle += s.vx * dt / s.radii[0]; s.vx *= 1 - std::min(1.f, 2.2f * dt);
                    if (std::fabs(s.vx) < 4) s.vx = 0;
                }
                int k = p->index(s.x);
                if (k < 0) { if (p->ground) gone.insert(i); else { s.surface = 0; s.vy = 0; } continue; }
                s.y += (p->span(k).top + std::min(7.f, p->h[k] * 0.35f) - s.y) * std::min(1.f, dt * 14);
                continue;
            }
            float py = s.y;
            s.vy += 1100 * dt; s.x += s.vx * dt; s.y += s.vy * dt; s.angle += s.vx * dt / 30;
            int t = stackTarget(s, i);
            if (t >= 0 && s.vy > 0 && std::none_of(merges.begin(), merges.end(), [&](auto& m) { return m.second == t; })) { merges.push_back({i, t}); continue; }
            if (s.radii.size() == 1 && std::hypot(s.vx, s.vy) > 300) {
                bool hit = false;
                for (int j = 0; j < (int)stacks.size() && !hit; j++) {
                    Stack& o = stacks[j]; if (j == i || !o.snowman() || !shown(o.surface)) continue;
                    auto cy = o.centers();
                    for (int b = 0; b < 3; b++) if (std::hypot(o.x - s.x, cy[b] - (s.y - s.radii[0])) < (o.radii[b] + s.radii[0]) * 0.8f) { o.wobble = s.vx >= 0 ? 0.35f : -0.35f; hit = true; break; }
                }
                if (hit) { smashed.insert(i); continue; }
            }
            if (s.vy > 0) for (Pile* p : surf) {
                int k = p->index(s.x); if (k < 0 || !fits(s, *p)) continue;
                float top = p->span(k).top;
                if (s.y < top || !(py < top + 1 || p->ground) || covered(s.x, p->frame.y0 + 1, *p)) continue;
                s.surface = p->id; s.y = top; s.vx *= 0.6f; s.vy = 0;
                for (int n = 0; n < 5; n++) emit(10, s.x + rnd(-14, 14), top, rnd(-90, 90), rnd(-110, -30), p->id, true);
                break;
            }
            if (s.y > low + 300) gone.insert(i);
        }
        for (auto& m : merges) {
            Stack& t = stacks[m.second];
            t.radii.push_back(stacks[m.first].radii[0]); gone.insert(m.first);
            if (t.snowman()) {
                auto o = t.radii; std::sort(o.rbegin(), o.rend());
                float b = std::max(17.f, o[0]);
                t.target = {b, clampf(o[1], b * 0.66f, b * 0.8f), clampf(o[2], b * 0.48f, b * 0.6f)};
                t.vx = 0; t.angle = 0; t.wobble = 0.2f;
                float cy = t.centers()[1];
                for (int n = 0; n < 26; n++) { float a = rnd(0, 6.28f); emit(rnd(8, 26), t.x, cy, std::cos(a) * rnd(80, 230), std::sin(a) * rnd(80, 230) - 60, 0, true); }
            }
        }
        for (int i : smashed) { burst(stacks[i]); gone.insert(i); }
        for (auto it = gone.rbegin(); it != gone.rend(); ++it) stacks.erase(stacks.begin() + *it);
        if (stacks.size() > 40) for (size_t i = 0; i < stacks.size(); i++) if (!stacks[i].held) { stacks.erase(stacks.begin() + i); break; }
    }

    // ---- snowball fights ----
    void splat(const Missile& m) { for (int i = 0; i < 12; i++) emit(rnd(5, 16), m.x, m.y, -m.vx * 0.15f + rnd(-130, 130), rnd(-170, 40), 0, true); }
    void stepFight(float dt, const std::vector<Pile*>& surf) {
        std::vector<int> ready;
        for (int i = 0; i < (int)stacks.size(); i++) {
            Stack& s = stacks[i];
            s.throwing = std::max(0.f, s.throwing - dt); s.foe.reset();
            if (s.hop > 0 || s.hopV > 0) { s.hopV -= 900 * dt; s.hop = std::max(0.f, s.hop + s.hopV * dt); if (s.hop == 0) s.hopV = 0; }
            if (!s.snowman() || s.held || !shown(s.surface) || covered(s.x, s.centers()[1], *pile(s.surface))) continue;
            ready.push_back(i);
        }
        if (ready.size() >= 2) for (int i : ready) {
            Stack& me = stacks[i]; int j = -1; float near = 1e9f;
            for (int k : ready) if (k != i) { float d = std::hypot(stacks[k].x - me.x, stacks[k].y - me.y); if (d < near) { near = d; j = k; } }
            const Stack& foe = stacks[j]; auto fc = foe.centers();
            me.foe = V2{foe.x, fc[2]};
            me.cool -= dt;
            if (me.cool > 0) continue;
            me.cool = rnd(1.3f, 3.2f); me.throwing = 0.35f;
            V2 hand = me.hand(foe.x);
            float dx = foe.x - hand.x, dy = fc[rnd(0, 1) < 0.5f ? 1 : 2] - hand.y, t = clampf(std::hypot(dx, dy) / 430, 0.5f, 1.5f);
            float off = rnd(0, 1) < 0.3f ? rnd(-75, 75) : rnd(-10, 10);
            missiles.push_back({hand.x, hand.y, (dx + off) / t, dy / t - missileG * t / 2, rnd(5, 7.5f), me.id});
        } else for (auto& s : stacks) s.cool = rnd(0.8f, 2.2f);

        for (size_t k = 0; k < missiles.size();) {
            Missile& m = missiles[k]; float py = m.y;
            m.age += dt; m.vy += missileG * dt; m.x += m.vx * dt; m.y += m.vy * dt;
            bool done = m.age > 5;
            for (int i : ready) {
                Stack& s = stacks[i]; if (done || s.id == m.owner) continue;
                auto cy = s.centers(); bool hit = false;
                for (int b = 0; b < 3; b++) hit |= std::hypot(m.x - s.x, m.y - cy[b]) < s.radii[b] * 0.85f + m.r;
                if (!hit) continue;
                s.wobble = m.vx >= 0 ? 0.3f : -0.3f; splat(m); done = true;
                for (auto& o : stacks) if (o.id == m.owner && o.hop == 0 && rnd(0, 1) < 0.5f) o.hopV = 210;
            }
            if (!done && m.vy > 0) for (Pile* p : surf) {
                int c = p->index(m.x); if (c < 0) continue;
                float top = p->span(c).top;
                if (!(py < top && m.y >= top) || covered(m.x, p->frame.y0 + 1, *p)) continue;
                p->add(m.r * m.r * 2, c, 3); splat(m); done = true; break;
            }
            if (done) missiles.erase(missiles.begin() + k); else k++;
        }
    }

    // ---- snowplow helpers ----
    float driveY(const Pile& p) const { return p.baseY() + (p.ground ? 0 : std::max(0.f, Plow::height - p.headroom)); }
    void stepPlow(float dt, const std::vector<Pile*>& surf) {
        if (!plow) {
            if (!plowVisits) return;
            plowIn -= dt;
            if (plowIn <= 0) plowIn = sendPlow(18) ? rnd(240, 420) : 15;
            return;
        }
        Plow& c = *plow; c.age += dt;
        Pile* p = c.surface ? pile(c.surface) : nullptr;
        if (p && p->visible) {
            c.x += c.dir * Plow::speed * dt; c.travelled += Plow::speed * dt; c.y = driveY(*p);
            clearUnder(*p, c);
            float far_ = c.dir > 0 ? p->frame.x1 : p->frame.x0;
            bool atEdge = c.dir > 0 ? far_ > c.screen.x1 - 20 : far_ < c.screen.x0 + 20;
            if (!atEdge && (far_ - c.x) * c.dir < -10) { c.surface = 0; c.vy = 0; }
        } else {
            c.surface = 0; float py = c.y;
            c.vy += 800 * dt; c.y += c.vy * dt;
            if (c.travelled > 0) c.x += c.dir * Plow::speed * dt;
            for (Pile* q : surf) {
                float y = driveY(*q);
                if (q->index(c.x) < 0 || c.y < y || !(py < y || q->ground) || covered(c.x, q->frame.y0 + 1, *q)) continue;
                c.surface = q->id; c.y = y; c.vy = 0;
                for (int n = 0; n < 14; n++) emit(20, c.x + rnd(-75, 75), y - 4, rnd(-160, 160), rnd(-200, -60), q->id, true);
                break;
            }
        }
        bool out = c.dir > 0 ? c.x > c.screen.x1 + 105 : c.x < c.screen.x0 - 105;
        if (out || c.age > 90 || c.y > c.screen.y1 + 200) plow.reset();
    }
    void clearUnder(Pile& p, const Plow& c) {
        int lo, hi;
        if (columns(p, c.x - Plow::half, c.x + Plow::half, lo, hi)) {
            float taken = 0, top = c.y;
            for (int i = lo; i <= hi; i++) if (p.h[i] > 0) { top = std::min(top, p.span(i).top); taken += p.h[i] * Pile::col; p.h[i] = 0; }
            if (taken > 0) bulldoze(p, taken, lo, hi, c.dir, c.x + c.dir * (Plow::half + 12), top, c.y, 260);
        }
        for (auto& s : stacks) if (s.surface == p.id && !s.snowman() && std::fabs(s.x - (c.x + c.dir * 48)) < 44 + s.radii[0]) s.vx = c.dir * Plow::speed * 1.35f;
    }
};
