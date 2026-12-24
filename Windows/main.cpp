// Snowfall for Windows: one self-contained program, no installer and no extra files.
#ifndef UNICODE
#define UNICODE
#define _UNICODE
#endif
#include "render.hpp"
#include <dwmapi.h>
#include <shellapi.h>
#include <cstdio>
#include <cstring>

#define ART_ID 10
#define ICON_ID 1
enum { WM_TRAY = WM_APP + 1, CMD_SNOW = 100, CMD_INT0 = 110, CMD_BRING = 120, CMD_SCRAPER, CMD_PLOW, CMD_VISITS, CMD_CLEAR, CMD_LOGIN, CMD_COMPAT, CMD_QUIT };

static HINSTANCE gInst; static HWND gMain, gHand;
static Sim gSim; static std::unique_ptr<Renderer> gR; static std::vector<uint32_t> gArt;
static float gScale = 1;                      // pixels per point
static bool gCompat = false, gRebuild = false, gHandHeld = false, gScraperHeld = false, gHandOn = false, gBusy = false;
static ScraperPose gScraper; static float gTiltTarget = 0;
static double gLast = 0, gLastPoll = 0, gLastChange = 0, gLastPrune = 0, gLastRaise = 0;
static UINT gShowMsg, gTaskbarMsg;
static std::optional<POINT> gTestCursor; static bool gTestForce = false;

static double now() { static LARGE_INTEGER f = [] { LARGE_INTEGER q; QueryPerformanceFrequency(&q); return q; }(); LARGE_INTEGER t; QueryPerformanceCounter(&t); return double(t.QuadPart) / f.QuadPart; }

// ---- settings (HKCU\Software\Snowfall) ----
static DWORD setting(const wchar_t* k, DWORD def) { DWORD v, n = 4; return RegGetValueW(HKEY_CURRENT_USER, L"Software\\Snowfall", k, RRF_RT_REG_DWORD, nullptr, &v, &n) == ERROR_SUCCESS ? v : def; }
static void setSetting(const wchar_t* k, DWORD v) { RegSetKeyValueW(HKEY_CURRENT_USER, L"Software\\Snowfall", k, REG_DWORD, &v, 4); }
static const wchar_t* kRun = L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
static bool loginOn() { return RegGetValueW(HKEY_CURRENT_USER, kRun, L"Snowfall", RRF_RT_REG_SZ, nullptr, nullptr, nullptr) == ERROR_SUCCESS; }
static void toggleLogin() {
    if (loginOn()) { RegDeleteKeyValueW(HKEY_CURRENT_USER, kRun, L"Snowfall"); return; }
    wchar_t path[MAX_PATH + 2] = L"\""; DWORD n = GetModuleFileNameW(nullptr, path + 1, MAX_PATH); if (!n || n >= MAX_PATH) return;
    wcscat(path, L"\""); RegSetKeyValueW(HKEY_CURRENT_USER, kRun, L"Snowfall", REG_SZ, path, DWORD((wcslen(path) + 1) * 2));
}

// ---- overlay: a click-through window over each monitor ----
struct Overlay {
    HWND hwnd = nullptr; RECT px{}; Rect area; int w = 0, h = 0; bool compat = false;
    Com<IDXGISwapChain1> chain; Com<IDCompositionDevice> comp; Com<IDCompositionTarget> target; Com<IDCompositionVisual> visual;
    Com<ID3D11Texture2D> tex, staging; Com<ID3D11RenderTargetView> rt;
    HDC dc = nullptr; HBITMAP bmp = nullptr; void* bits = nullptr;

    ~Overlay() { rt.reset(); visual.reset(); target.reset(); comp.reset(); chain.reset(); if (dc) DeleteDC(dc); if (bmp) DeleteObject(bmp); if (hwnd) DestroyWindow(hwnd); }

    bool create(RECT r, bool wantCompat) {
        px = r; w = r.right - r.left; h = r.bottom - r.top;
        area = {r.left / gScale, r.top / gScale, r.right / gScale, r.bottom / gScale};
        compat = wantCompat || gR->soft || !modern();
        if (compat && !classic()) return false;
        ShowWindow(hwnd, SW_SHOWNOACTIVATE);
        return true;
    }
    void window(DWORD extra) {
        if (hwnd) DestroyWindow(hwnd);
        hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | extra, L"SnowfallOverlay", L"", WS_POPUP,
                               px.left, px.top, w, h, nullptr, nullptr, gInst, nullptr);
    }
    /// DirectComposition: the graphics card blends the snow over the desktop.
    bool modern() {
        window(WS_EX_NOREDIRECTIONBITMAP);
        if (!hwnd) return false;
        SetLayeredWindowAttributes(hwnd, 0, 255, LWA_ALPHA);
        HMODULE lib = LoadLibraryExW(L"dcomp.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        typedef HRESULT(WINAPI * Create)(IDXGIDevice*, REFIID, void**);
        auto make = lib ? (Create)(void*)GetProcAddress(lib, "DCompositionCreateDevice") : nullptr;
        if (!make) return false;
        Com<IDXGIDevice> dx; Com<IDXGIAdapter> ad; Com<IDXGIFactory2> fac;
        if (FAILED(gR->dev->QueryInterface(__uuidof(IDXGIDevice), (void**)dx.put())) || FAILED(dx->GetAdapter(ad.put())) || FAILED(ad->GetParent(__uuidof(IDXGIFactory2), (void**)fac.put()))) return false;
        DXGI_SWAP_CHAIN_DESC1 d{}; d.Width = w; d.Height = h; d.Format = DXGI_FORMAT_B8G8R8A8_UNORM; d.SampleDesc.Count = 1; d.BufferUsage = DXGI_USAGE_RENDER_TARGET_OUTPUT;
        d.BufferCount = 2; d.SwapEffect = DXGI_SWAP_EFFECT_FLIP_SEQUENTIAL; d.AlphaMode = DXGI_ALPHA_MODE_PREMULTIPLIED; d.Scaling = DXGI_SCALING_STRETCH;
        if (FAILED(fac->CreateSwapChainForComposition(gR->dev.p, &d, nullptr, chain.put()))) return false;
        if (FAILED(chain->GetBuffer(0, __uuidof(ID3D11Texture2D), (void**)tex.put())) || FAILED(gR->dev->CreateRenderTargetView(tex.p, nullptr, rt.put()))) return false;
        tex.reset();
        return SUCCEEDED(make(dx.p, __uuidof(IDCompositionDevice), (void**)comp.put())) && SUCCEEDED(comp->CreateTargetForHwnd(hwnd, TRUE, target.put())) &&
               SUCCEEDED(comp->CreateVisual(visual.put())) && SUCCEEDED(visual->SetContent(chain.p)) && SUCCEEDED(target->SetRoot(visual.p)) && SUCCEEDED(comp->Commit());
    }
    /// Compatibility: draw off screen and hand Windows the finished picture.
    bool classic() {
        rt.reset(); visual.reset(); target.reset(); comp.reset(); chain.reset();
        window(0); if (!hwnd) return false;
        if (!gR->soft && !targets()) return false;
        BITMAPINFO bi{}; bi.bmiHeader = {sizeof(BITMAPINFOHEADER), w, -h, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
        dc = CreateCompatibleDC(nullptr); bmp = CreateDIBSection(dc, &bi, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!bmp) return false;
        SelectObject(dc, bmp); return true;
    }
    bool targets() {
        D3D11_TEXTURE2D_DESC t{}; t.Width = w; t.Height = h; t.MipLevels = t.ArraySize = 1; t.Format = DXGI_FORMAT_B8G8R8A8_UNORM; t.SampleDesc.Count = 1; t.BindFlags = D3D11_BIND_RENDER_TARGET;
        if (FAILED(gR->dev->CreateTexture2D(&t, nullptr, tex.put())) || FAILED(gR->dev->CreateRenderTargetView(tex.p, nullptr, rt.put()))) return false;
        t.BindFlags = 0; t.Usage = D3D11_USAGE_STAGING; t.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
        return SUCCEEDED(gR->dev->CreateTexture2D(&t, nullptr, staging.put()));
    }
    bool readback() {
        gR->ctx->CopyResource(staging.p, tex.p); D3D11_MAPPED_SUBRESOURCE m;
        if (FAILED(gR->ctx->Map(staging.p, 0, D3D11_MAP_READ, 0, &m))) return false;
        for (int y = 0; y < h; y++) memcpy((char*)bits + y * w * 4, (char*)m.pData + y * m.RowPitch, w * 4);
        gR->ctx->Unmap(staging.p, 0); return true;
    }
    HRESULT show(bool sync) {
        if (gR->soft) gR->drawSoft(bits, w, h, area);
        else {
            gR->draw(rt.p, w, h, area);
            if (!compat) return chain->Present(sync ? 1 : 0, 0);
            if (!readback()) return DXGI_ERROR_DEVICE_REMOVED;
        }
        POINT at{px.left, px.top}, zero{}; SIZE sz{w, h}; BLENDFUNCTION bf{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(hwnd, nullptr, &at, &sz, dc, &zero, 0, &bf, ULW_ALPHA);
        return S_OK;
    }
};
static std::vector<std::unique_ptr<Overlay>> gOverlays;

static void loadArt() {      // run-length packed RGBA
    HRSRC r = FindResourceW(nullptr, MAKEINTRESOURCEW(ART_ID), (LPCWSTR)RT_RCDATA); if (!r) return;
    auto p = (const uint8_t*)LockResource(LoadResource(nullptr, r)); size_t n = SizeofResource(nullptr, r);
    gArt.reserve(kAtlasW * kAtlasH);
    for (size_t i = 0; i + 2 <= n;) {
        uint16_t c; memcpy(&c, p + i, 2); i += 2; uint32_t v;
        if (c & 0x8000) { memcpy(&v, p + i, 4); i += 4; gArt.insert(gArt.end(), c & 0x7fff, v); }
        else for (int k = 0; k < c; k++) { memcpy(&v, p + i, 4); i += 4; gArt.push_back(v); }
    }
    gArt.resize(kAtlasW * kAtlasH);
}

static void parkScraper() { if (!gSim.screens.empty()) { auto& s = gSim.screens[0].frame; gScraper.x = s.x1 - 80; gScraper.y = s.y1 - 60; } }

static bool rebuild() {
    gOverlays.clear();
    if (!gR) {
        gR = std::make_unique<Renderer>();
        gR->init(gArt, strstr(GetCommandLineA(), "--soft") != nullptr);
    }
    struct Mon { RECT r; float top; bool primary; }; std::vector<Mon> mons;
    HDC sdc = GetDC(nullptr); gScale = std::max(1.f, GetDeviceCaps(sdc, LOGPIXELSX) / 96.f); ReleaseDC(nullptr, sdc);
    EnumDisplayMonitors(nullptr, nullptr, [](HMONITOR m, HDC, LPRECT, LPARAM p) -> BOOL {
        MONITORINFO i{}; i.cbSize = sizeof i; if (!GetMonitorInfoW(m, &i)) return TRUE;
        // Stop at the taskbar so it stays usable, and never cover a monitor completely,
        // or Windows would take the snow for a full-screen program.
        RECT r{i.rcWork.left, i.rcMonitor.top, i.rcWork.right, i.rcWork.bottom};
        if (EqualRect(&r, &i.rcMonitor)) r.bottom--;
        ((std::vector<Mon>*)p)->push_back({r, (float)i.rcWork.top, (i.dwFlags & MONITORINFOF_PRIMARY) != 0}); return TRUE;
    }, (LPARAM)&mons);
    std::stable_sort(mons.begin(), mons.end(), [](auto& a, auto& b) { return a.primary > b.primary; });
    std::vector<ScreenInfo> info;
    for (auto& m : mons) {
        auto o = std::make_unique<Overlay>(); if (!o->create(m.r, gCompat)) continue;
        info.push_back({(uint32_t)info.size() + 1, o->area, m.top / gScale}); gOverlays.push_back(std::move(o));
    }
    if (gOverlays.empty()) return false;
    gSim.setScreens(info);
    bool on = false; for (auto& s : info) on |= s.frame.has(gScraper.x, gScraper.y);
    if (!on) parkScraper();
    gLast = 0; gRebuild = false; return true;
}

// ---- window tracking ----
struct EnumCtx { std::vector<WindowInfo> list; bool sawOverlay = false, above = false; };
static BOOL CALLBACK onWindow(HWND h, LPARAM lp) {
    auto& c = *(EnumCtx*)lp;
    if (!gOverlays.empty() && h == gOverlays[0]->hwnd) { c.sawOverlay = true; return TRUE; }
    if (!IsWindowVisible(h) || IsIconic(h)) return TRUE;
    DWORD pid; GetWindowThreadProcessId(h, &pid); if (pid == GetCurrentProcessId()) return TRUE;
    LONG ex = GetWindowLongW(h, GWL_EXSTYLE), st = GetWindowLongW(h, GWL_STYLE);
    if (ex & (WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT)) return TRUE;
    if ((st & WS_CAPTION) != WS_CAPTION && GetWindowTextLengthW(h) == 0) return TRUE;
    DWORD cloaked = 0; DwmGetWindowAttribute(h, DWMWA_CLOAKED, &cloaked, sizeof cloaked); if (cloaked) return TRUE;
    wchar_t cls[64] = L""; GetClassNameW(h, cls, 64);
    for (auto skip : {L"Progman", L"WorkerW", L"Shell_TrayWnd", L"Shell_SecondaryTrayWnd", L"Windows.UI.Core.CoreWindow"}) if (!wcscmp(cls, skip)) return TRUE;
    RECT r; if (FAILED(DwmGetWindowAttribute(h, DWMWA_EXTENDED_FRAME_BOUNDS, &r, sizeof r)) || IsRectEmpty(&r)) GetWindowRect(h, &r);
    if (IsZoomed(h)) {       // maximised windows reach slightly past the screen edges
        MONITORINFO m{}; m.cbSize = sizeof m; if (GetMonitorInfoW(MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST), &m)) IntersectRect(&r, &r, &m.rcWork);
    }
    Rect f{r.left / gScale, r.top / gScale, r.right / gScale, r.bottom / gScale};
    if (f.w() < 120 || f.h() < 60) return TRUE;
    if (!c.sawOverlay) c.above = true;
    c.list.push_back({(uint32_t)(uintptr_t)h, f}); return TRUE;
}
static bool exists(uint32_t id) { return IsWindow((HWND)(uintptr_t)id); }
static void poll(double t) {
    float dt = gLastPoll ? float(t - gLastPoll) : 0; gLastPoll = t;
    EnumCtx c; EnumWindows(onWindow, (LPARAM)&c);
    bool same = c.list.size() == gSim.windows.size();
    for (size_t i = 0; same && i < c.list.size(); i++) same = c.list[i].id == gSim.windows[i].id && c.list[i].frame == gSim.windows[i].frame;
    if (!same) gLastChange = t;
    gSim.sync(c.list, dt, exists);
    if (c.above && t - gLastRaise > 1) {     // an always-on-top window got in front of the snow
        gLastRaise = t;
        for (auto& o : gOverlays) SetWindowPos(o->hwnd, HWND_TOPMOST, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
    }
}

// ---- cursor, scraper and snowballs ----
static POINT cursorPx() { if (gTestCursor) return *gTestCursor; POINT p{}; GetCursorPos(&p); return p; }
static V2 toPt(POINT p) { return {p.x / gScale, p.y / gScale}; }
static bool overScraper(V2 q) {
    if (!gScraper.visible) return false;
    float dx = std::fabs(q.x - gScraper.x), up = gScraper.y - q.y;
    return (up >= -4 && up <= 36 && dx <= 40) || (up > 36 && up <= 134 && dx <= 12);
}
static void bringScraper() { V2 q = toPt(cursorPx()); gScraper.visible = true; setSetting(L"Scraper", 1); gScraper.x = q.x; gScraper.y = q.y + 10; }
static void letGo() { if (gHandHeld) gSim.release(); gHandHeld = gScraperHeld = false; gTiltTarget = 0; }
static void followCursor(float dt) {
    POINT m = cursorPx(); V2 q = toPt(m);
    gSim.moveCursor(q, dt);
    if (gScraperHeld) {
        V2 a{gScraper.x, gScraper.y}, b{q.x, q.y + 10};
        if (a.x != b.x || a.y != b.y) { gScraper.x = b.x; gScraper.y = b.y; gTiltTarget = clampf((b.x - a.x) * 0.03f, -0.4f, 0.4f); gSim.scrape(a, b, 38, 28); }
    }
    gScraper.tilt += (gTiltTarget - gScraper.tilt) * std::min(1.f, dt * 12); gTiltTarget *= 1 - std::min(1.f, dt * 4);
    bool pressed = ((GetAsyncKeyState(VK_LBUTTON) | GetAsyncKeyState(VK_RBUTTON) | GetAsyncKeyState(VK_MBUTTON)) & 0x8000) != 0;
    if (gHandHeld || gScraperHeld) { if (!pressed && !gTestCursor) letGo(); return; }
    if (pressed && !gTestCursor) return;     // a drag that began elsewhere belongs to that program
    bool want = overScraper(q) || gSim.canGrab(q, gTestForce || (GetAsyncKeyState(VK_CONTROL) & 0x8000));
    if (want) {
        int s = int(48 * gScale);
        SetWindowPos(gHand, HWND_TOPMOST, m.x - s / 2, m.y - s / 2, s, s, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    } else if (gHandOn) ShowWindow(gHand, SW_HIDE);
    gHandOn = want;
}
/// An all-but-invisible patch kept under the pointer while it is over something you can pick up.
static LRESULT CALLBACK handProc(HWND h, UINT m, WPARAM w, LPARAM l) {
    switch (m) {
    case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
    case WM_LBUTTONDOWN: { V2 q = toPt(cursorPx()); if (overScraper(q)) { gScraperHeld = true; gScraper.x = q.x; gScraper.y = q.y + 10; } else { gHandHeld = true; gSim.grab(q); } SetCapture(h); return 0; }
    case WM_LBUTTONUP: letGo(); ReleaseCapture(); return 0;
    case WM_SETCURSOR: SetCursor(LoadCursor(nullptr, IDC_HAND)); return TRUE;
    }
    return DefWindowProcW(h, m, w, l);
}

// ---- frame ----
static void frame() {
    if (gBusy) return;
    gBusy = true;
    if (gRebuild && !rebuild()) { gBusy = false; Sleep(500); gRebuild = true; return; }
    double t = now(); float dt = gLast ? float(std::min(0.05, t - gLast)) : 1 / 60.f; gLast = t;
    bool busy = (GetAsyncKeyState(VK_LBUTTON) & 0x8000) || t - gLastChange < 1;
    if (t - gLastPoll > (busy ? 0 : 0.1)) poll(t);
    if (t - gLastPrune > 20) { gLastPrune = t; gSim.prune(exists); }
    followCursor(dt); gSim.step(dt); gR->build(gSim, gScraper);
    bool first = true;
    for (auto& o : gOverlays) {
        HRESULT hr = o->show(first); first = false;
        if (hr == DXGI_ERROR_DEVICE_REMOVED || hr == DXGI_ERROR_DEVICE_RESET) { gOverlays.clear(); gR.reset(); gRebuild = true; break; }
    }
    gBusy = false;
}

// ---- tray menu ----
static void tray(DWORD op) {
    NOTIFYICONDATAW n{}; n.cbSize = sizeof n; n.hWnd = gMain; n.uID = 1; n.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP; n.uCallbackMessage = WM_TRAY;
    n.hIcon = (HICON)LoadImageW(gInst, MAKEINTRESOURCEW(ICON_ID), IMAGE_ICON, GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), LR_SHARED);
    wcscpy(n.szTip, L"Snowfall"); Shell_NotifyIconW(op, &n);
}
static void menu() {
    HMENU m = CreatePopupMenu(), s = CreatePopupMenu();
    auto add = [](HMENU h, int id, const wchar_t* t, bool on = false) { AppendMenuW(h, MF_STRING | (on ? MF_CHECKED : 0), id, t); };
    add(m, CMD_SNOW, L"Snowing", gSim.snowing);
    for (int i = 0; i < 3; i++) add(s, CMD_INT0 + i, kIntensity[i].title, i == gSim.intensity);
    AppendMenuW(m, MF_POPUP, (UINT_PTR)s, L"Snowfall"); AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
    add(m, CMD_BRING, L"Bring Scraper to Pointer\tCtrl+Alt+S"); add(m, CMD_SCRAPER, L"Show Scraper", gScraper.visible); AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
    add(m, CMD_PLOW, L"Send Snowplow Now"); add(m, CMD_VISITS, L"Snowplow Visits", gSim.plowVisits); add(m, CMD_CLEAR, L"Clear All Snow"); AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
    add(m, CMD_LOGIN, L"Open at Login", loginOn()); add(m, CMD_COMPAT, L"Compatibility Drawing (if you can't see snow)", gCompat); AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
    add(m, CMD_QUIT, L"Quit Snowfall");
    POINT p; GetCursorPos(&p); SetForegroundWindow(gMain);
    SetTimer(gMain, 1, 15, nullptr);          // keep snowing while the menu is open
    int c = TrackPopupMenu(m, TPM_RETURNCMD | TPM_NONOTIFY, p.x, p.y, 0, gMain, nullptr);
    KillTimer(gMain, 1); DestroyMenu(m);
    switch (c) {
    case CMD_SNOW: gSim.snowing = !gSim.snowing; break;
    case CMD_INT0: case CMD_INT0 + 1: case CMD_INT0 + 2: gSim.intensity = c - CMD_INT0; setSetting(L"Intensity", gSim.intensity); break;
    case CMD_BRING: bringScraper(); break;
    case CMD_SCRAPER: gScraper.visible = !gScraper.visible; setSetting(L"Scraper", gScraper.visible); if (gScraper.visible) parkScraper(); break;
    case CMD_PLOW: gSim.sendPlow(); break;
    case CMD_VISITS: gSim.plowVisits = !gSim.plowVisits; setSetting(L"Plow", gSim.plowVisits); break;
    case CMD_CLEAR: gSim.clearAll(); break;
    case CMD_LOGIN: toggleLogin(); break;
    case CMD_COMPAT: gCompat = !gCompat; setSetting(L"Compat", gCompat); gRebuild = true; break;
    case CMD_QUIT: DestroyWindow(gMain); break;
    }
}
static void welcome() {
    SetTimer(gMain, 1, 15, nullptr);
    MessageBoxW(gMain, L"It's snowing! Snow lands on your windows and builds up over the next several minutes.\n\n"
        L"Snowballs: press on piled-up snow and drag to roll one. To use snow that covers a window's contents, hold Ctrl while you drag. Stack three to make a snowman. Two or more snowmen start a snowball fight.\n\n"
        L"Clearing: drag the scraper through the snow (Ctrl+Alt+S brings it to your pointer), or wait for the snowplow.\n\n"
        L"Everything else, including Quit, is in the snowflake icon's menu near the clock. It may be behind the little arrow.", L"Snowfall", MB_OK);
    KillTimer(gMain, 1);
}
static LRESULT CALLBACK mainProc(HWND h, UINT m, WPARAM w, LPARAM l) {
    if (m == gTaskbarMsg && m) { tray(NIM_ADD); return 0; }       // Explorer restarted
    if (m == gShowMsg && m) { menu(); return 0; }                 // opened a second time
    switch (m) {
    case WM_TRAY: if (l == WM_LBUTTONUP || l == WM_RBUTTONUP) menu(); return 0;
    case WM_HOTKEY: if (!gScraperHeld) bringScraper(); return 0;
    case WM_TIMER: frame(); return 0;
    case WM_DISPLAYCHANGE: case WM_DPICHANGED: gRebuild = true; return 0;
    case WM_SETTINGCHANGE: if (w == SPI_SETWORKAREA) gRebuild = true; return 0;
    case WM_DESTROY: tray(NIM_DELETE); PostQuitMessage(0); return 0;
    }
    return DefWindowProcW(h, m, w, l);
}

#include "tests.hpp"

int WINAPI WinMain(HINSTANCE inst, HINSTANCE, LPSTR cmd, int) {
    gInst = inst;
    bool selftest = strstr(cmd, "--selftest"), live = strstr(cmd, "--livetest");
    if (auto f = (BOOL(WINAPI*)(HANDLE))(void*)GetProcAddress(GetModuleHandleW(L"user32.dll"), "SetProcessDpiAwarenessContext")) f((HANDLE)-4);   // per monitor, v2
    // Windows 11 rounds window corners; earlier versions don't.
    OSVERSIONINFOW v{}; v.dwOSVersionInfoSize = sizeof v;
    if (auto f = (LONG(WINAPI*)(OSVERSIONINFOW*))(void*)GetProcAddress(GetModuleHandleW(L"ntdll.dll"), "RtlGetVersion")) f(&v);
    Pile::corner = v.dwBuildNumber >= 22000 ? 8.f : 0.f;
    loadArt();
    if (selftest) return selfTest();

    gShowMsg = RegisterWindowMessageW(L"SnowfallShowMenu"); gTaskbarMsg = RegisterWindowMessageW(L"TaskbarCreated");
    CreateMutexW(nullptr, FALSE, L"SnowfallOnlyOne");
    if (GetLastError() == ERROR_ALREADY_EXISTS) { AllowSetForegroundWindow(ASFW_ANY); PostMessageW(HWND_BROADCAST, gShowMsg, 0, 0); return 0; }
    WNDCLASSW c{}; c.hInstance = inst; c.lpfnWndProc = mainProc; c.lpszClassName = L"SnowfallMain"; c.hIcon = LoadIconW(inst, MAKEINTRESOURCEW(ICON_ID)); RegisterClassW(&c);
    c.lpfnWndProc = DefWindowProcW; c.lpszClassName = L"SnowfallOverlay"; RegisterClassW(&c);
    c.lpfnWndProc = handProc; c.lpszClassName = L"SnowfallHand"; c.hbrBackground = (HBRUSH)GetStockObject(WHITE_BRUSH); RegisterClassW(&c);
    gMain = CreateWindowExW(WS_EX_TOOLWINDOW, L"SnowfallMain", L"Snowfall", WS_POPUP, 0, 0, 0, 0, nullptr, nullptr, inst, nullptr);
    gHand = CreateWindowExW(WS_EX_LAYERED | WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE, L"SnowfallHand", L"", WS_POPUP, 0, 0, 48, 48, nullptr, nullptr, inst, nullptr);
    SetLayeredWindowAttributes(gHand, 0, 1, LWA_ALPHA);
    gSim.intensity = std::min<DWORD>(2, setting(L"Intensity", 1)); gSim.plowVisits = setting(L"Plow", 1); gScraper.visible = setting(L"Scraper", 1);
    gCompat = setting(L"Compat", 0) || strstr(cmd, "--compat");
    if (!rebuild()) return 1;
    tray(NIM_ADD); RegisterHotKey(gMain, 1, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'S');
    timeBeginPeriod(1);
    if (live) { gSim.rate = 25; gLive = now(); }
    else if (!setting(L"Welcomed", 0)) { setSetting(L"Welcomed", 1); PostMessageW(gMain, WM_NULL, 0, 0); welcome(); }
    MSG m;
    for (;;) {
        while (PeekMessageW(&m, nullptr, 0, 0, PM_REMOVE)) { if (m.message == WM_QUIT) { gOverlays.clear(); return 0; } TranslateMessage(&m); DispatchMessageW(&m); }
        double t = now(); frame(); if (live) liveTest();
        double left = 0.0135 - (now() - t);   // about 60 to 72 frames a second at most
        if (left > 0) MsgWaitForMultipleObjects(0, nullptr, FALSE, DWORD(left * 1000), QS_ALLINPUT);
    }
}
