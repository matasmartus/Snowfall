// --selftest: pretend windows, checks and pictures. --livetest: a short run on the real desktop.
#pragma once
static double gLive = 0; static int gStage = 0;
static FILE* logFile() { static FILE* f = fopen("snowfall-test.txt", "w"); return f; }
#define SAY(...) do { fprintf(logFile(), __VA_ARGS__); fflush(logFile()); } while (0)

static void snap(Renderer& r, Sim& sim, const char* name, const ScraperPose& pose) {
    const int S = 2, W = 1280 * S, H = 800 * S; std::vector<uint8_t> px(W * H * 4);
    r.build(sim, pose);
    if (r.soft) r.drawSoft(px.data(), W, H, {0, 0, 1280, 800});
    else {
        D3D11_TEXTURE2D_DESC t{}; t.Width = W; t.Height = H; t.MipLevels = t.ArraySize = 1; t.Format = DXGI_FORMAT_B8G8R8A8_UNORM; t.SampleDesc.Count = 1; t.BindFlags = D3D11_BIND_RENDER_TARGET;
        Com<ID3D11Texture2D> tex, st; Com<ID3D11RenderTargetView> rt; r.dev->CreateTexture2D(&t, nullptr, tex.put()); r.dev->CreateRenderTargetView(tex.p, nullptr, rt.put());
        t.BindFlags = 0; t.Usage = D3D11_USAGE_STAGING; t.CPUAccessFlags = D3D11_CPU_ACCESS_READ; r.dev->CreateTexture2D(&t, nullptr, st.put());
        r.draw(rt.p, W, H, {0, 0, 1280, 800}); r.ctx->CopyResource(st.p, tex.p);
        D3D11_MAPPED_SUBRESOURCE m; if (FAILED(r.ctx->Map(st.p, 0, D3D11_MAP_READ, 0, &m))) { SAY("FAIL readback\n"); return; }
        for (int y = 0; y < H; y++) memcpy(&px[y * W * 4], (char*)m.pData + y * m.RowPitch, W * 4);
        r.ctx->Unmap(st.p, 0);
    }
    std::vector<uint8_t> out(W * H * 4);
    for (int y = 0; y < H; y++) for (int x = 0; x < W; x++) {
        const uint8_t* s = &px[(y * W + x) * 4]; int bg[3] = {107, 69, 41};
        for (auto& w : sim.windows) if (w.frame.has(x / float(S), y / float(S))) { bool bar = y / float(S) < w.frame.y0 + 30; bg[0] = bg[1] = bg[2] = bar ? 70 : 245; break; }
        for (int c = 0; c < 3; c++) out[(y * W + x) * 4 + c] = uint8_t(std::min(255, s[c] + bg[c] * (255 - s[3]) / 255));
    }
    BITMAPFILEHEADER fh{0x4d42, DWORD(54 + out.size()), 0, 0, 54}; BITMAPINFOHEADER ih{40, W, -H, 1, 32, BI_RGB, 0, 0, 0, 0, 0};
    FILE* f = fopen(name, "wb"); fwrite(&fh, 14, 1, f); fwrite(&ih, 40, 1, f); fwrite(out.data(), 1, out.size(), f); fclose(f);
}

static int selfTest() {
    int bad = 0; auto check = [&](const char* n, bool ok) { SAY("%s %s\n", ok ? "PASS" : "FAIL", n); bad += !ok; };
    Renderer r; r.init(gArt, false);
    SAY("INFO drawing with %s %s\n", r.soft ? "the processor:" : "Direct3D", r.error.c_str());
    { Com<ID3DBlob> v, f, e; bool ok = r.compileShaders(v, f, e); check("graphics card shaders compile", ok); if (!ok) SAY("%s\n", r.error.c_str()); }
    Sim sim; sim.plowVisits = false; sim.setScreens({{1, {0, 0, 1280, 800}, 0}});
    WindowInfo a{11, {90, 330, 710, 660}}, b{12, {560, 230, 1160, 630}}; ScraperPose pose{true, 1200, 740, 0};
    auto yes = [](uint32_t) { return true; }; auto no = [](uint32_t) { return false; };
    auto run = [&](float s) { for (int i = 0; i < int(s * 60); i++) sim.step(1 / 60.f); };
    auto fill = [&](uint32_t id, float v) { Pile* p = sim.pile(id); for (int i = 0; i < p->n(); i++) p->h[i] = std::max(p->h[i], std::min(v, p->limit(i))); };
    sim.sync({a, b}, 0, yes); run(60); float early = sim.pile(11)->maxHeight(); run(420);
    check("snow piles up over time", early > 0.5f && sim.pile(11)->maxHeight() > early * 2 && sim.grounds[0]->maxHeight() > 2);
    check("empty desktop is click-through", !sim.canGrab({300, 120}, true));
    check("snow over window contents needs Ctrl", !sim.canGrab({300, 334}, false) && sim.canGrab({300, 334}, true));
    auto drag = [&](std::vector<V2> p) {
        sim.moveCursor(p[0], 1 / 60.f); sim.grab(p[0]); V2 at = p[0];
        for (size_t i = 1; i < p.size(); i++) { int n = std::max(1, int(std::hypot(p[i].x - at.x, p[i].y - at.y) / 6)); for (int k = 1; k <= n; k++) { sim.moveCursor({at.x + (p[i].x - at.x) * k / n, at.y + (p[i].y - at.y) * k / n}, 1 / 60.f); sim.step(1 / 60.f); } at = p[i]; }
        for (int i = 0; i < 20; i++) { sim.moveCursor(at, 1 / 60.f); sim.step(1 / 60.f); }
        sim.release();
    };
    fill(11, 30); drag({{180, 316}, {420, 316}, {300, 316}}); run(1);
    check("dragging rolls a snowball", sim.stacks.size() == 1 && sim.stacks[0].radii[0] > 14 && sim.stacks[0].surface == 11);
    for (int n = 2; n <= 3 && !sim.stacks.empty(); n++) { fill(11, 30); float top = sim.stacks[0].topY(), x = sim.stacks[0].x; drag({{460, 316}, {660, 316}, {460, 316}, {460, top - 70}, {x, top - 50}}); run(1.5f); }
    check("three snowballs make a snowman", sim.stacks.size() == 1 && sim.stacks[0].snowman());
    run(3); check("one snowman doesn't fight", sim.missiles.empty());
    { int rose = 0, followed = 0, powder = 0, lifted = 0;
      for (int k = 0; k < 240; k++) {
          std::vector<std::pair<float, float>> was; for (auto& f : sim.flakes) was.push_back({f.phase, f.y});
          std::sort(was.begin(), was.end());
          sim.moveCursor({150.f + k * 3, 700.f - (k % 40) * 16}, 1 / 60.f); sim.step(1 / 60.f);
          for (auto& f : sim.flakes) { auto it = std::lower_bound(was.begin(), was.end(), std::make_pair(f.phase, -1e9f)); if (it != was.end() && it->first == f.phase) { followed++; rose += f.y <= it->second; } }
      }
      check("flakes keep falling around the cursor", followed > 1000 && !rose);
      sim.clumps.clear(); sim.cursor.reset(); fill(12, 30); Pile* p = sim.pile(12);
      for (int k = 0; k < 30; k++) {
          float x = p->frame.x0 + 300 + k * 8; int c = p->index(x); if (c < 0) continue;
          sim.moveCursor({x, p->span(c).top + 1}, 1 / 60.f);
          for (auto& q : sim.clumps) { powder++; lifted += q.vy < 0; } sim.clumps.clear();
      }
      check("brushed snow falls instead of jumping up", powder > 0 && !lifted); }
    Stack rival(900, 230, {32, 25, 18}); rival.surface = 12; sim.stacks.push_back(rival);
    size_t had = 0; int thrown = 0; bool shot = false;
    for (int f = 0; f < 1200; f++) { sim.step(1 / 60.f); if (sim.missiles.size() > had) thrown++; had = sim.missiles.size(); if (!shot && f > 200 && had) { snap(r, sim, "win-fight.bmp", pose); shot = true; } }
    check("two snowmen fight", thrown > 8 && sim.stacks.size() == 2);
    fill(12, 60); float full = sim.pile(12)->total(); check("plow sets off", sim.sendPlow());
    bool pic = false; int t = 0; std::set<uint32_t> seen;
    while (sim.plow && t++ < 6000) { if (sim.plow->surface) seen.insert(sim.plow->surface); if (!pic && sim.plow->surface && sim.plow->travelled > 190) { snap(r, sim, "win-plow.bmp", pose); pic = true; } sim.step(1 / 60.f); }
    check("plow clears a window and leaves", t < 5400 && seen.count(12) && sim.pile(12)->total() < full * 0.2f);
    check("plow spares the snowmen", sim.stacks.size() == 2);
    for (int x = 40; x < 780; x += 9) { sim.scrape({(float)x, 330}, {x + 9.f, 330}, 38, 28); sim.step(1 / 60.f); }
    check("scraper clears snow and snowmen", sim.pile(11)->total() < 900 && sim.stacks.size() == 1);
    fill(12, 40); sim.sync({a}, 1 / 60.f, no); check("closed window drops its snow", !sim.pile(12) && sim.clumps.size() > 50);
    SAY("%s\n", bad ? "SOME FAILED" : "ALL PASSED"); return bad;
}

static void liveTest() {
    double t = now() - gLive;
    if (gStage == 0 && t > 14) {
        gStage = 1; float deep = 0; for (auto& w : gSim.windows) deep = std::max(deep, gSim.pile(w.id)->maxHeight());
        SAY("overlays %d, drawing: %s, scale %.2f\n", (int)gOverlays.size(), gOverlays[0]->compat ? (gR->soft ? "processor" : "compatibility") : "DirectComposition", gScale);
        SAY("windows tracked %d, deepest %.1f, ground %.1f, flakes %d\n", (int)gSim.windows.size(), deep, gSim.grounds[0]->maxHeight(), (int)gSim.flakes.size());
        for (auto& w : gSim.windows) { wchar_t n[80] = L""; GetWindowTextW((HWND)(uintptr_t)w.id, n, 80); SAY("  window \"%ls\" %.0f,%.0f %.0fx%.0f\n", n, w.frame.x0, w.frame.y0, w.frame.w(), w.frame.h()); }
        double a = now(); for (int i = 0; i < 20; i++) frame(); SAY("average frame: %.1f ms\n", (now() - a) * 50);
        int blocked = 0; RECT r = gOverlays[0]->px;
        for (int x = r.left + 5; x < r.right; x += 40) for (int y = r.top + 5; y < r.bottom; y += 40) { HWND h = WindowFromPoint({x, y}); for (auto& o : gOverlays) blocked += h == o->hwnd; }
        SAY("points where the snow layer blocks clicks: %d\n", blocked);
        Pile* g = gSim.grounds[0].get(); int spot = g->index(gSim.screens[0].frame.x0 + 200);      // press where the ground snow is deepest
        for (int i = spot; i < g->n() * 2 / 3; i++) if (g->h[i] > g->h[spot]) spot = i;
        gTestCursor = POINT{LONG((g->frame.x0 + (spot + 0.5f) * Pile::col) * gScale), LONG((gSim.screens[0].frame.y1 - 10) * gScale)}; gTestForce = true;
    }
    if (gStage == 1 && t > 14.6) { gStage = 2; SAY("hand catches the press: %d\n", WindowFromPoint(*gTestCursor) == gHand); SendMessageW(gHand, WM_LBUTTONDOWN, 0, 0); }
    if (gStage == 2 && t < 16.5) gTestCursor->x += 4;
    if (gStage == 2 && t > 16.5) { gStage = 3; SAY("rolled snowball radius: %.1f\n", gSim.stacks.empty() ? 0.f : gSim.stacks.back().radii[0]); SendMessageW(gHand, WM_LBUTTONUP, 0, 0); SAY("plow sent: %d\n", gSim.sendPlow()); gTestCursor = POINT{LONG(gScraper.x * gScale), LONG((gScraper.y - 10) * gScale)}; }
    if (gStage == 3 && t > 17) { gStage = 4; SendMessageW(gHand, WM_LBUTTONDOWN, 0, 0); SAY("scraper held: %d\n", gScraperHeld); }
    if (gStage == 4 && t < 19) gTestCursor->x -= 6;
    if (gStage == 4 && t > 19) { SendMessageW(gHand, WM_LBUTTONUP, 0, 0); SAY("scraper released: %d\nDONE\n", !gScraperHeld); gStage = 5; DestroyWindow(gMain); }
}
