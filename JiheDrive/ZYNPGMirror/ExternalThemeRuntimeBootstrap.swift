import Foundation

/// ZEEWHO 主题 JS 宿主桥：由 ZEEWHO 客户端反编译提取的运行时垫片（ZeewhoUtils / ZeewhoLayout / 命令录制器）。
/// 仅负责执行主题脚本并输出扁平绘制命令，实际绘制由 ExternalThemeCommandRenderer 完成。
enum ExternalThemeRuntimeBootstrap {
    static let script: String = #"""
(function(global) {
  "use strict";
  if (global.__zeewho_bootstrapped) return;
  global.__zeewho_bootstrapped = true;

  var measureCanvas = document.createElement("canvas");
  var measureCtx = measureCanvas.getContext("2d");

  global.ZeewhoUtils = Object.freeze({
    clamp: function(v, lo, hi) {
      var n = Number(v);
      if (!isFinite(n)) return lo;
      return n < lo ? lo : (n > hi ? hi : n);
    },
    lerp: function(a, b, t) {
      var u = global.ZeewhoUtils.clamp(t, 0, 1);
      return a + (b - a) * u;
    },
    smoothstep: function(t) {
      var u = global.ZeewhoUtils.clamp(t, 0, 1);
      return u * u * (3 - 2 * u);
    },
    damp: function(current, target, lambda, dt) {
      var c = Number(current);
      var t = Number(target);
      if (!isFinite(c)) return isFinite(t) ? t : 0;
      if (!isFinite(t)) return c;
      var k = 1 - Math.exp(-Math.max(0.01, Number(lambda) || 8) * Math.max(0, Number(dt) || 0.016));
      return c + (t - c) * k;
    },
    formatDistance: function(meters) {
      var m = Number(meters);
      if (!isFinite(m) || m < 0) return "--";
      if (m >= 1000) return (m / 1000).toFixed(m >= 10000 ? 0 : 1) + " km";
      return Math.round(m) + " m";
    },
    formatDuration: function(seconds) {
      var s = Number(seconds);
      if (!isFinite(s) || s <= 0) return "--";
      var totalMin = Math.max(1, Math.round(s / 60));
      if (totalMin >= 60) {
        return Math.floor(totalMin / 60) + "时" + (totalMin % 60) + "分";
      }
      return totalMin + "分";
    },
    formatPower: function(watts) {
      if (watts === null || watts === undefined) return "-- kW";
      var w = Number(watts);
      if (!isFinite(w)) return "-- kW";
      var kw = w / 1000;
      return (kw >= 0 ? "" : "-") + Math.abs(kw).toFixed(1) + " kW";
    },
    formatAspectRatio: function(width, height) {
      var w = Math.round(Number(width) || 0);
      var h = Math.round(Number(height) || 0);
      if (w <= 0 || h <= 0) return "--";
      var a = w, b = h;
      while (b !== 0) { var t = a % b; a = b; b = t; }
      var rw = w / Math.max(1, a);
      var rh = h / Math.max(1, a);
      var ratio = w / h;
      var dec = ratio.toFixed(2) + ":1";
      if (rw <= 32 && rh <= 20) return rw + ":" + rh + " (" + dec + ")";
      var stds = [[16/9, "16:9"], [16/10, "16:10"], [21/9, "21:9"], [4/3, "4:3"], [3/2, "3:2"], [2, "2:1"], [5/3, "5:3"]];
      for (var i = 0; i < stds.length; i++) {
        if (Math.abs(ratio - stds[i][0]) / stds[i][0] <= 0.015) return "≈" + stds[i][1] + " (" + dec + ")";
      }
      return dec + " (" + rw + ":" + rh + ")";
    }
  });

  global.ZeewhoLayout = (function() {
    var U = global.ZeewhoUtils;
    function makeRect(x, y, w, h) {
      var rx = Number(x) || 0;
      var ry = Number(y) || 0;
      var rw = Math.max(0, Number(w) || 0);
      var rh = Math.max(0, Number(h) || 0);
      return { x: rx, y: ry, w: rw, h: rh, right: rx + rw, bottom: ry + rh };
    }
    function optNum(v, fallback) {
      if (v === undefined || v === null) return fallback;
      var n = Number(v);
      return isFinite(n) ? n : fallback;
    }
    function nonNeg(v) {
      var n = Number(v);
      return (isFinite(n) && n > 0) ? n : 0;
    }
    function insetRect(rect, top, right, bottom, left) {
      var src = rect || {};
      var rx = optNum(src.x, 0);
      var ry = optNum(src.y, 0);
      var rw = Math.max(0, optNum(src.w, 0));
      var rh = Math.max(0, optNum(src.h, 0));
      var t = optNum(top, 0);
      var r = (right === undefined) ? t : optNum(right, 0);
      var b = (bottom === undefined) ? t : optNum(bottom, 0);
      var l = (left === undefined) ? r : optNum(left, 0);
      return makeRect(rx + l, ry + t, Math.max(0, rw - l - r), Math.max(0, rh - t - b));
    }
    function fitOrCover(container, targetAspect, isCover) {
      var c = container || {};
      var cx = optNum(c.x, 0);
      var cy = optNum(c.y, 0);
      var cw = Math.max(0, optNum(c.w, 0));
      var ch = Math.max(0, optNum(c.h, 0));
      var ta = Number(targetAspect);
      if (!isFinite(ta) || ta <= 0) ta = (cw > 0 && ch > 0) ? (cw / ch) : 1;
      if (cw <= 0 || ch <= 0) return { x: cx, y: cy, w: 0, h: 0, right: cx, bottom: cy, scale: 0 };
      var ca = cw / ch;
      var w, h;
      if (isCover ? (ca > ta) : (ca < ta)) { w = cw; h = cw / ta; } else { h = ch; w = ch * ta; }
      var x = cx + (cw - w) * 0.5;
      var y = cy + (ch - h) * 0.5;
      var scale = isCover ? Math.max(w / cw, h / ch) : Math.min(w / cw, h / ch);
      return { x: x, y: y, w: w, h: h, right: x + w, bottom: y + h, scale: scale };
    }
    function metrics(data, state, opts) {
      var o = opts || {};
      var rawRefW = Number(o.refW);
      var rawRefH = Number(o.refH);
      var refW = (isFinite(rawRefW) && rawRefW > 0) ? rawRefW : 1024;
      var refH = (isFinite(rawRefH) && rawRefH > 0) ? rawRefH : 600;
      var s = (data && data.screen) || (state && state.env) || {};
      var rawW = Number(s.width);
      var rawH = Number(s.height);
      var w = Math.max(160, (isFinite(rawW) && rawW > 0) ? rawW : refW);
      var h = Math.max(120, (isFinite(rawH) && rawH > 0) ? rawH : refH);
      var rawPW = Number(s.pixelWidth);
      var rawPH = Number(s.pixelHeight);
      var pw = Math.max(1, Math.round((isFinite(rawPW) && rawPW > 0) ? rawPW : w));
      var ph = Math.max(1, Math.round((isFinite(rawPH) && rawPH > 0) ? rawPH : h));
      var sx = w / refW;
      var sy = h / refH;
      var u = Math.min(sx, sy);
      var aspect = pw / ph;
      var logicalAspect = w / h;
      var aspectText = s.aspectText || U.formatAspectRatio(pw, ph);
      var rawInsets = (s && s.insets) || (state && state.env && state.env.insets) || {};
      var insets = { top: nonNeg(rawInsets.top), right: nonNeg(rawInsets.right), bottom: nonNeg(rawInsets.bottom), left: nonNeg(rawInsets.left) };
      var safe = insetRect({ x: 0, y: 0, w: w, h: h }, insets.top, insets.right, insets.bottom, insets.left);
      var showScreenInfo = Boolean((data && data.settings && data.settings.showScreenInfo) || (s && s.showInfo));
      var hostHandled = Boolean(s && s.overlayHandledByHost);
      return {
        w: w, h: h, pw: pw, ph: ph, sx: sx, sy: sy, u: u,
        aspect: aspect, logicalAspect: logicalAspect, aspectText: aspectText,
        insets: insets, safe: safe,
        isNarrow: logicalAspect < 1.85,
        isUltraWide: logicalAspect >= 2.3,
        showScreenInfo: showScreenInfo,
        hostHandled: hostHandled,
        px: function(v) { return (Number(v) || 0) * sx; },
        py: function(v) { return (Number(v) || 0) * sy; },
        sp: function(v) { return (Number(v) || 0) * u; }
      };
    }
    function threeZone(m, opts) {
      var met = (m && m.safe) ? m : metrics(null, null);
      var safe = met.safe;
      var u = (isFinite(Number(met.u)) && Number(met.u) > 0) ? Number(met.u) : 1;
      var o = opts || {};
      var navMix = U.clamp(optNum(o.navMix, 0), 0, 1);
      var topH = Math.max(0, optNum(o.topH, Math.round(U.clamp(safe.h * 0.108, 36 * u, 64 * u))));
      var botH = Math.max(0, optNum(o.botH, Math.round(U.clamp(safe.h * 0.088, 30 * u, 52 * u))));
      var padX = Math.max(0, optNum(o.padX, Math.round(U.clamp(safe.w * 0.025, 16 * u, 36 * u))));
      var gap = Math.max(0, optNum(o.gap, Math.round(U.clamp(safe.w * 0.018, 12 * u, 26 * u))));
      var leftRatio = U.clamp(optNum(o.leftRatio, 0.255), 0, 0.48);
      var rightRatio = U.clamp(optNum(o.rightRatio, 0.255), 0, 0.48);
      var navRatio = U.clamp(optNum(o.navRatio, 0.42), 0.1, 0.6);

      var innerW = Math.max(0, safe.w - padX * 2);
      var topBar = makeRect(safe.x + padX, safe.y, innerW, Math.min(topH, safe.h));
      var botBar = makeRect(safe.x + padX, Math.max(topBar.bottom, safe.bottom - botH), innerW, Math.min(botH, Math.max(0, safe.h - topBar.h)));
      var body = makeRect(safe.x + padX, topBar.bottom, innerW, Math.max(0, botBar.y - topBar.bottom));

      var wingMinW = Math.min(150 * u, body.w);
      var wingMaxW = Math.max(wingMinW, 340 * u);
      var leftW = Math.round(U.clamp(body.w * U.lerp(leftRatio, leftRatio * 0.86, navMix), wingMinW, wingMaxW));
      var rightW = Math.round(U.clamp(body.w * rightRatio, wingMinW, wingMaxW));
      var navMaxW = body.w * 0.48;
      var navW = Math.round(U.clamp(body.w * navRatio, Math.min(240 * u, navMaxW), navMaxW));

      var left = makeRect(body.x, body.y, leftW, body.h);
      var right = makeRect(Math.max(body.x, body.right - rightW), body.y, rightW, body.h);
      var nav = makeRect(Math.max(body.x, body.right - navW), body.y, navW, body.h);

      var centerX = left.right + gap;
      var centerRight = U.lerp(right.x - gap, nav.x - gap, navMix);
      var centerW = Math.max(0, centerRight - centerX);
      var center = makeRect(centerX, body.y, centerW, body.h);

      var dial = { cx: center.x + center.w * 0.5, cy: center.y + center.h * 0.5, r: Math.max(40, Math.min(center.w * 0.47, center.h * 0.47)) };
      var wingAlpha = U.clamp(1 - navMix * 2.2, 0, 1);
      return { topBar: topBar, botBar: botBar, body: body, left: left, center: center, right: right, nav: nav, dial: dial, wingAlpha: wingAlpha };
    }
    function drawScreenInfo(ctx, m, opts) {
      if (!ctx || !m || !m.showScreenInfo || m.hostHandled) return;
      var o = opts || {};
      var u = (isFinite(Number(m.u)) && Number(m.u) > 0) ? Number(m.u) : 1;
      var safe = m.safe || makeRect(0, 0, m.w || 1024, m.h || 600);
      var safeRight = optNum(safe.right, safe.x + safe.w);
      var safeBottom = optNum(safe.bottom, safe.y + safe.h);
      var label = m.pw + "×" + m.ph + " · " + m.aspectText;
      var fs = Math.max(10, Math.min(15, 12 * Math.max(0.8, u)));
      var style = { size: fs, font: "din", weight: "bold", align: "center", baseline: "middle", color: o.color || "#F1F5F9", monoDigits: true };
      var measured = (typeof ctx.measureText === "function") ? ctx.measureText(label, style) : null;
      var tw = (measured && isFinite(measured.width)) ? measured.width : (label.length * fs * 0.62);
      var padX = Math.max(8, 10 * u);
      var margin = Math.max(0, optNum(o.margin, Math.max(8, 12 * u)));
      var maxPillW = Math.max(40, safe.w - margin * 2);
      var pillW = Math.min(maxPillW, tw + padX * 2);
      var pillH = Math.max(20, fs + 10 * Math.max(0.8, u));
      var align = o.align || "bottom-right";
      var isLeft = (align === "bottom-left" || align === "top-left");
      var isTop = (align === "top-right" || align === "top-left");
      var px = U.clamp(isLeft ? (safe.x + margin) : (safeRight - margin - pillW), safe.x, Math.max(safe.x, safeRight - pillW));
      var py = U.clamp(isTop ? (safe.y + margin) : (safeBottom - margin - pillH), safe.y, Math.max(safe.y, safeBottom - pillH));
      style.maxWidth = Math.max(20, pillW - padX * 2 + 1);
      if (typeof ctx.save === "function") ctx.save();
      if (typeof ctx.setAlpha === "function") ctx.setAlpha(1);
      if (typeof ctx.clearShadow === "function") ctx.clearShadow();
      ctx.fillRect(px, py, pillW, pillH, o.bg || "rgba(12, 16, 24, 0.86)", pillH / 2);
      ctx.strokeRect(px, py, pillW, pillH, o.border || "rgba(255, 255, 255, 0.24)", 1, pillH / 2);
      ctx.drawText(label, px + pillW / 2, py + pillH / 2, style);
      if (typeof ctx.restore === "function") ctx.restore();
    }
    return Object.freeze({
      metrics: metrics,
      inset: insetRect,
      fitRect: function(c, a) { return fitOrCover(c, a, false); },
      coverRect: function(c, a) { return fitOrCover(c, a, true); },
      threeZone: threeZone,
      drawScreenInfo: drawScreenInfo
    });
  })();

  var __measureCache = Object.create(null);
  var __measureCacheCount = 0;

  function cachedMeasureText(text, style) {
    var str = String(text === undefined || text === null ? "" : text);
    if (!str.length) return { width: 0, height: 0 };
    var st = style || {};
    var rawSz = Number(st.size);
    var sz = Math.min(320, Math.max(6, isFinite(rawSz) ? rawSz : 20));
    var wgt = String(st.weight || "bold").toLowerCase();
    var fam = String(st.font || "system").toLowerCase();
    var rawKern = Number(st.kern);
    var kern = isFinite(rawKern) ? rawKern : 0;
    var key = str + "|" + Math.round(sz * 10) + "|" + fam + "|" + wgt + "|" + Math.round(kern * 10);
    var hit = __measureCache[key];
    if (hit) return { width: hit.width, height: hit.height };
    var width;
    if (measureCtx) {
      var cssWeight = (wgt === "medium") ? "500" : (wgt === "semibold" ? "600" : (wgt === "heavy" ? "800" : "700"));
      var cssFamily = (fam === "din" || fam === "dinalternate") ? "'DIN Alternate', 'DIN Condensed', sans-serif" : "-apple-system, sans-serif";
      measureCtx.font = cssWeight + " " + sz + "px " + cssFamily;
      var m = measureCtx.measureText(str);
      width = Math.max(0, m.width + Math.max(0, str.length - 1) * kern);
    } else {
      width = str.length * sz * 0.6;
    }
    var height = sz * 1.15;
    if (__measureCacheCount >= 512) {
      __measureCache = Object.create(null);
      __measureCacheCount = 0;
    }
    __measureCache[key] = { width: width, height: height };
    __measureCacheCount++;
    return { width: width, height: height };
  }

  function createRecorder(cmds) {
    function num(v, d) { var n = Number(v); return isFinite(n) ? n : d; }
    return Object.freeze({
      save: function() { cmds.push({ op: "save" }); },
      restore: function() { cmds.push({ op: "restore" }); },
      translate: function(dx, dy) { cmds.push({ op: "translate", dx: num(dx, 0), dy: num(dy, 0) }); },
      scale: function(sx, sy) { var s = num(sx, 1); cmds.push({ op: "scale", sx: s, sy: sy === undefined ? s : num(sy, 1) }); },
      rotate: function(deg) { cmds.push({ op: "rotate", deg: num(deg, 0) }); },
      setAlpha: function(a) { cmds.push({ op: "setAlpha", alpha: a === undefined ? 1 : num(a, 1) }); },
      setShadow: function(blur, color, ox, oy) { cmds.push({ op: "setShadow", blur: num(blur, 0), color: String(color || "rgba(0,0,0,0.5)"), ox: num(ox, 0), oy: num(oy, 0) }); },
      clearShadow: function() { cmds.push({ op: "clearShadow" }); },
      clipRect: function(x, y, w, h, radius) { cmds.push({ op: "clipRect", x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), radius: num(radius, 0) }); },
      clear: function(color) { cmds.push({ op: "clear", color: String(color || "#000000") }); },
      fillRect: function(x, y, w, h, color, radius) { cmds.push({ op: "fillRect", x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), color: String(color || "#FFFFFF"), radius: num(radius, 0) }); },
      strokeRect: function(x, y, w, h, color, lw, radius) { cmds.push({ op: "strokeRect", x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), color: String(color || "#FFFFFF"), lw: lw === undefined ? 1 : num(lw, 1), radius: num(radius, 0) }); },
      fillCircle: function(cx, cy, r, color) { cmds.push({ op: "fillCircle", cx: num(cx, 0), cy: num(cy, 0), r: num(r, 0), color: String(color || "#FFFFFF") }); },
      strokeCircle: function(cx, cy, r, color, lw) { cmds.push({ op: "strokeCircle", cx: num(cx, 0), cy: num(cy, 0), r: num(r, 0), color: String(color || "#FFFFFF"), lw: lw === undefined ? 1 : num(lw, 1) }); },
      drawLine: function(x1, y1, x2, y2, color, lw, cap) { cmds.push({ op: "drawLine", x1: num(x1, 0), y1: num(y1, 0), x2: num(x2, 0), y2: num(y2, 0), color: String(color || "#FFFFFF"), lw: lw === undefined ? 1 : num(lw, 1), cap: String(cap || "round") }); },
      drawArc: function(cx, cy, r, startDeg, endDeg, color, lw, cap) { cmds.push({ op: "drawArc", cx: num(cx, 0), cy: num(cy, 0), r: num(r, 0), startDeg: num(startDeg, 0), endDeg: num(endDeg, 0), color: String(color || "#FFFFFF"), lw: lw === undefined ? 4 : num(lw, 4), cap: String(cap || "round") }); },
      fillLinearGradient: function(x, y, w, h, x1, y1, x2, y2, colors, locations, radius) { cmds.push({ op: "fillLinearGradient", x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), x1: num(x1, 0), y1: num(y1, 0), x2: num(x2, 0), y2: num(y2, 0), colors: Array.isArray(colors) ? colors : [], locations: Array.isArray(locations) ? locations : null, radius: num(radius, 0) }); },
      drawRadialGlow: function(cx, cy, r, innerColor, outerColor) { cmds.push({ op: "drawRadialGlow", cx: num(cx, 0), cy: num(cy, 0), r: num(r, 0), innerColor: String(innerColor || "#FFFFFF"), outerColor: String(outerColor || "rgba(0,0,0,0)") }); },
      beginPath: function() { cmds.push({ op: "beginPath" }); },
      moveTo: function(x, y) { cmds.push({ op: "moveTo", x: num(x, 0), y: num(y, 0) }); },
      lineTo: function(x, y) { cmds.push({ op: "lineTo", x: num(x, 0), y: num(y, 0) }); },
      quadTo: function(cpx, cpy, x, y) { cmds.push({ op: "quadTo", cpx: num(cpx, 0), cpy: num(cpy, 0), x: num(x, 0), y: num(y, 0) }); },
      pathArc: function(cx, cy, r, startDeg, endDeg, anticlockwise) { cmds.push({ op: "pathArc", cx: num(cx, 0), cy: num(cy, 0), r: num(r, 0), startDeg: num(startDeg, 0), endDeg: num(endDeg, 0), anticlockwise: Boolean(anticlockwise) }); },
      pathRect: function(x, y, w, h, radius) { cmds.push({ op: "pathRect", x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), radius: num(radius, 0) }); },
      closePath: function() { cmds.push({ op: "closePath" }); },
      fillPath: function(color, evenOdd) { cmds.push({ op: "fillPath", color: String(color || "#FFFFFF"), evenOdd: Boolean(evenOdd) }); },
      strokePath: function(color, lw, cap, join, dash) { cmds.push({ op: "strokePath", color: String(color || "#FFFFFF"), lw: lw === undefined ? 1 : num(lw, 1), cap: String(cap || "round"), join: String(join || "round"), dash: Array.isArray(dash) ? dash : null }); },
      clipPath: function(evenOdd) { cmds.push({ op: "clipPath", evenOdd: Boolean(evenOdd) }); },
      drawText: function(text, x, y, style) { cmds.push({ op: "drawText", text: String(text === undefined || text === null ? "" : text), x: num(x, 0), y: num(y, 0), style: style || {} }); },
      drawGradientText: function(text, x, y, colors, style) { cmds.push({ op: "drawGradientText", text: String(text === undefined || text === null ? "" : text), x: num(x, 0), y: num(y, 0), colors: Array.isArray(colors) ? colors : [], style: style || {} }); },
      measureText: cachedMeasureText,
      drawImage: function(path, cx, cy, w, h, opts) { cmds.push({ op: "drawImage", path: String(path || ""), cx: num(cx, 0), cy: num(cy, 0), w: num(w, 0), h: num(h, 0), opts: opts || {} }); },
      drawMedia: function(path, x, y, w, h, opts) { cmds.push({ op: "drawMedia", path: String(path || ""), x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), opts: opts || {} }); },
      drawNavViewport: function(x, y, w, h, opts) { cmds.push({ op: "drawNavViewport", x: num(x, 0), y: num(y, 0), w: num(w, 0), h: num(h, 0), opts: opts || {} }); },
      drawBaseTheme: function(themeId, opts) { cmds.push({ op: "drawBaseTheme", themeId: String(themeId || "classic"), opts: opts || {} }); }
    });
  }

  function createPackedRecorder(cmds) {
    function num(v, d) {
      if (typeof v === "number") return (v === v && v !== Infinity && v !== -Infinity) ? v : d;
      var n = Number(v);
      return isFinite(n) ? n : d;
    }
    return Object.freeze({
      save: function() { cmds.push(0); },
      restore: function() { cmds.push(1); },
      translate: function(dx, dy) { cmds.push(2, num(dx, 0), num(dy, 0)); },
      scale: function(sx, sy) { var s = num(sx, 1); cmds.push(3, s, sy === undefined ? s : num(sy, 1)); },
      rotate: function(deg) { cmds.push(4, num(deg, 0)); },
      setAlpha: function(a) { cmds.push(5, a === undefined ? 1 : num(a, 1)); },
      setShadow: function(blur, color, ox, oy) { cmds.push(6, num(blur, 0), String(color || "rgba(0,0,0,0.5)"), num(ox, 0), num(oy, 0)); },
      clearShadow: function() { cmds.push(7); },
      clipRect: function(x, y, w, h, radius) { cmds.push(8, num(x, 0), num(y, 0), num(w, 0), num(h, 0), num(radius, 0)); },
      clear: function(color) { cmds.push(9, String(color || "#000000")); },
      fillRect: function(x, y, w, h, color, radius) { cmds.push(10, num(x, 0), num(y, 0), num(w, 0), num(h, 0), String(color || "#FFFFFF"), num(radius, 0)); },
      strokeRect: function(x, y, w, h, color, lw, radius) { cmds.push(11, num(x, 0), num(y, 0), num(w, 0), num(h, 0), String(color || "#FFFFFF"), lw === undefined ? 1 : num(lw, 1), num(radius, 0)); },
      fillCircle: function(cx, cy, r, color) { cmds.push(12, num(cx, 0), num(cy, 0), num(r, 0), String(color || "#FFFFFF")); },
      strokeCircle: function(cx, cy, r, color, lw) { cmds.push(13, num(cx, 0), num(cy, 0), num(r, 0), String(color || "#FFFFFF"), lw === undefined ? 1 : num(lw, 1)); },
      drawLine: function(x1, y1, x2, y2, color, lw, cap) { cmds.push(14, num(x1, 0), num(y1, 0), num(x2, 0), num(y2, 0), String(color || "#FFFFFF"), lw === undefined ? 1 : num(lw, 1), String(cap || "round")); },
      drawArc: function(cx, cy, r, startDeg, endDeg, color, lw, cap) { cmds.push(15, num(cx, 0), num(cy, 0), num(r, 0), num(startDeg, 0), num(endDeg, 0), String(color || "#FFFFFF"), lw === undefined ? 4 : num(lw, 4), String(cap || "round")); },
      fillLinearGradient: function(x, y, w, h, x1, y1, x2, y2, colors, locations, radius) { cmds.push(16, num(x, 0), num(y, 0), num(w, 0), num(h, 0), num(x1, 0), num(y1, 0), num(x2, 0), num(y2, 0), Array.isArray(colors) ? colors : [], Array.isArray(locations) ? locations : null, num(radius, 0)); },
      drawRadialGlow: function(cx, cy, r, innerColor, outerColor) { cmds.push(17, num(cx, 0), num(cy, 0), num(r, 0), String(innerColor || "#FFFFFF"), String(outerColor || "rgba(0,0,0,0)")); },
      beginPath: function() { cmds.push(18); },
      moveTo: function(x, y) { cmds.push(19, num(x, 0), num(y, 0)); },
      lineTo: function(x, y) { cmds.push(20, num(x, 0), num(y, 0)); },
      quadTo: function(cpx, cpy, x, y) { cmds.push(21, num(cpx, 0), num(cpy, 0), num(x, 0), num(y, 0)); },
      pathArc: function(cx, cy, r, startDeg, endDeg, anticlockwise) { cmds.push(22, num(cx, 0), num(cy, 0), num(r, 0), num(startDeg, 0), num(endDeg, 0), anticlockwise ? 1 : 0); },
      pathRect: function(x, y, w, h, radius) { cmds.push(23, num(x, 0), num(y, 0), num(w, 0), num(h, 0), num(radius, 0)); },
      closePath: function() { cmds.push(24); },
      fillPath: function(color, evenOdd) { cmds.push(25, String(color || "#FFFFFF"), evenOdd ? 1 : 0); },
      strokePath: function(color, lw, cap, join, dash) { cmds.push(26, String(color || "#FFFFFF"), lw === undefined ? 1 : num(lw, 1), String(cap || "round"), String(join || "round"), Array.isArray(dash) ? dash : null); },
      clipPath: function(evenOdd) { cmds.push(27, evenOdd ? 1 : 0); },
      drawText: function(text, x, y, style) { cmds.push(28, String(text === undefined || text === null ? "" : text), num(x, 0), num(y, 0), style || null); },
      drawGradientText: function(text, x, y, colors, style) { cmds.push(29, String(text === undefined || text === null ? "" : text), num(x, 0), num(y, 0), Array.isArray(colors) ? colors : [], style || null); },
      measureText: cachedMeasureText,
      drawImage: function(path, cx, cy, w, h, opts) { cmds.push(30, String(path || ""), num(cx, 0), num(cy, 0), num(w, 0), num(h, 0), opts || null); },
      drawMedia: function(path, x, y, w, h, opts) { cmds.push(31, String(path || ""), num(x, 0), num(y, 0), num(w, 0), num(h, 0), opts || null); },
      drawNavViewport: function(x, y, w, h, opts) { cmds.push(32, num(x, 0), num(y, 0), num(w, 0), num(h, 0), opts || null); },
      drawBaseTheme: function(themeId, opts) { cmds.push(33, String(themeId || "classic"), opts || null); }
    });
  }

  var packedCmds = [];
  var packedCtx = createPackedRecorder(packedCmds);
  var cachedInsets = Object.freeze({ top: 0, bottom: 0, left: 0, right: 0 });
  var themes = Object.create(null);
  var useTick = 0;

  function compileTheme(script, frameworkJs) {
    var registered = null;
    var api = Object.freeze({
      apiVersion: 1,
      register: function(impl) {
        if (!impl || typeof impl.onRender !== "function") {
          throw new Error("ZeewhoTheme.register 需要包含 onRender(ctx, data, state) 函数");
        }
        registered = impl;
      }
    });
    var fn = new Function(
      "ZeewhoTheme", "ZeewhoUtils", "ZeewhoLayout",
      "fetch", "XMLHttpRequest", "WebSocket", "setTimeout", "setInterval", "clearTimeout", "clearInterval",
      (frameworkJs ? (frameworkJs + "\n") : "") + script
    );
    fn(api, global.ZeewhoUtils, global.ZeewhoLayout, undefined, undefined, undefined, undefined, undefined, undefined, undefined);
    if (!registered || typeof registered.onRender !== "function") {
      throw new Error("未调用 ZeewhoTheme.register({ onRender(ctx, data, state) { ... } })");
    }
    return registered;
  }

  global.__zeewho_dispose = function(themeId) {
    var keys = Object.keys(themes);
    for (var i = 0; i < keys.length; i++) {
      var k = keys[i];
      if (k === themeId || (themes[k] && themes[k].themeId === themeId)) {
        delete themes[k];
      }
    }
  };

  global.__zeewho_validate_json = function(payloadStr) {
    try {
      var p = JSON.parse(payloadStr);
      compileTheme(p.script || "", p.frameworkJs || "");
      return "";
    } catch (e) {
      return String(e && e.message ? e.message : e);
    }
  };

  function runEntry(p, dataJson, packed) {
    var themeId = p.themeId;
    var rk = p.runtimeKey || themeId;
    var rev = Number(p.revision || 0);
    var hasScript = typeof p.script === "string" && p.script.length > 0;
    var entry = themes[rk];
    useTick++;
    if (hasScript) {
      var key = String(rev) + ":" + p.script.length + ":" + (p.frameworkJs || "").length;
      if (!entry || entry.key !== key || entry.script !== p.script || entry.frameworkJs !== (p.frameworkJs || "")) {
        var impl = compileTheme(p.script, p.frameworkJs || "");
        var existingKeys = Object.keys(themes);
        if (existingKeys.length >= 16 && !themes[rk]) {
          var oldestKey = existingKeys[0];
          for (var i = 1; i < existingKeys.length; i++) {
            if (themes[existingKeys[i]].lastUsed < themes[oldestKey].lastUsed) {
              oldestKey = existingKeys[i];
            }
          }
          delete themes[oldestKey];
        }
        entry = {
          themeId: themeId,
          key: key,
          rev: rev,
          script: p.script,
          frameworkJs: p.frameworkJs || "",
          impl: impl,
          state: {},
          lastW: 0, lastH: 0, lastPW: 0, lastPH: 0, lastScreenId: "",
          lastIsPreview: false, lastShowInfo: false, lastOverlayHost: false,
          cachedScreen: null,
          lastSettings: null,
          cachedSettings: {},
          lastPacked: "",
          lastUsed: useTick
        };
        themes[rk] = entry;
      } else {
        entry.lastUsed = useTick;
      }
    } else {
      if (!entry || entry.rev !== rev) {
        return null;
      }
      entry.lastUsed = useTick;
    }

    var data = {};
    try { data = JSON.parse(dataJson || "{}") || {}; } catch (_) { data = {}; }

    var settingsChanged = false;
    if (typeof p.settingsJson === "string") {
      var nextSettingsJson = p.settingsJson || "{}";
      if (entry.lastSettings !== nextSettingsJson) {
        entry.lastSettings = nextSettingsJson;
        try { entry.cachedSettings = JSON.parse(nextSettingsJson) || {}; } catch (_) { entry.cachedSettings = {}; }
        settingsChanged = true;
      }
    } else if (entry.lastSettings === null) {
      entry.lastSettings = "{}";
      entry.cachedSettings = {};
      settingsChanged = true;
    }
    if (!data.settings) data.settings = entry.cachedSettings;

    var w = Number(p.width) || 1024;
    var h = Number(p.height) || 600;
    var pw = Number(p.pixelWidth) || w;
    var ph = Number(p.pixelHeight) || h;
    var screenId = String(p.screenId || "auto");
    var isPreview = Boolean(p.isPreview);
    var showInfo = Boolean(p.showScreenInfo);
    var overlayHost = Boolean(p.overlayHandledByHost);

    var needInit = !entry.cachedScreen ||
                   Math.abs(entry.lastW - w) > 0.5 || Math.abs(entry.lastH - h) > 0.5 ||
                   Math.abs(entry.lastPW - pw) > 0.5 || Math.abs(entry.lastPH - ph) > 0.5 ||
                   entry.lastScreenId !== screenId;
    var screenChanged = needInit ||
                        entry.lastIsPreview !== isPreview ||
                        entry.lastShowInfo !== showInfo ||
                        entry.lastOverlayHost !== overlayHost;
    if (screenChanged) {
      var aspectRatio = ph > 0 ? (pw / ph) : 0;
      var aspectText = global.ZeewhoUtils.formatAspectRatio(pw, ph);
      entry.lastW = w; entry.lastH = h; entry.lastPW = pw; entry.lastPH = ph;
      entry.lastScreenId = screenId;
      entry.lastIsPreview = isPreview;
      entry.lastShowInfo = showInfo;
      entry.lastOverlayHost = overlayHost;
      entry.cachedScreen = {
        width: w, height: h, pixelWidth: pw, pixelHeight: ph,
        aspectRatio: aspectRatio, aspectText: aspectText,
        screenId: screenId, isPreview: isPreview,
        showInfo: showInfo, overlayHandledByHost: overlayHost,
        insets: cachedInsets
      };
    }
    data.screen = entry.cachedScreen;

    if (needInit) {
      var env = {
        apiVersion: 1, width: w, height: h, pixelWidth: pw, pixelHeight: ph,
        aspectRatio: entry.cachedScreen.aspectRatio, aspectText: entry.cachedScreen.aspectText,
        screenId: screenId, insets: cachedInsets, isPreview: isPreview
      };
      entry.state.env = env;
      if (typeof entry.impl.onInit === "function") entry.impl.onInit(env, entry.state);
    }
    if (settingsChanged) {
      if (typeof entry.impl.onSettingsChange === "function") {
        entry.impl.onSettingsChange(entry.cachedSettings, entry.state);
      }
    }
    if (packed) {
      packedCmds.length = 0;
      entry.impl.onRender(packedCtx, data, entry.state);
      return packedCmds;
    }
    var cmds = [];
    var ctx = createRecorder(cmds);
    entry.impl.onRender(ctx, data, entry.state);
    return cmds;
  }

  global.__zeewho_render_fast = function(p, dataJson) {
    try {
      var cmds = runEntry(p, dataJson, false);
      if (cmds === null) return JSON.stringify({ error: "runtime missing" });
      return JSON.stringify({ cmds: cmds });
    } catch (e) {
      return JSON.stringify({ error: String(e && e.message ? e.message : e) });
    }
  };

  global.__zeewho_render_packed_fast = function(p, dataJson) {
    try {
      var rk = p.runtimeKey || p.themeId;
      var cmds = runEntry(p, dataJson, true);
      if (cmds === null) return "M";
      var json = JSON.stringify(cmds);
      packedCmds.length = 0;
      var entry = themes[rk];
      if (p.canReuseLast && entry && entry.lastPacked === json) {
        return "=";
      }
      if (entry) entry.lastPacked = json;
      return "P:" + json;
    } catch (e) {
      packedCmds.length = 0;
      return "E:" + String(e && e.message ? e.message : e);
    }
  };

  global.__zeewho_tick_packed = function(rk, rev, canReuse, dataObj) {
    try {
      var entry = themes[rk];
      if (!entry || entry.rev !== rev) return "M";
      useTick++;
      entry.lastUsed = useTick;
      var data = (dataObj && typeof dataObj === "object") ? dataObj : {};
      if (!data.settings) data.settings = entry.cachedSettings;
      data.screen = entry.cachedScreen;
      packedCmds.length = 0;
      entry.impl.onRender(packedCtx, data, entry.state);
      var json = JSON.stringify(packedCmds);
      packedCmds.length = 0;
      if (canReuse && entry.lastPacked === json) {
        return "=";
      }
      entry.lastPacked = json;
      return "P:" + json;
    } catch (e) {
      packedCmds.length = 0;
      return "E:" + String(e && e.message ? e.message : e);
    }
  };

  global.__zeewho_render_json = function(payloadStr) {
    try {
      var p = JSON.parse(payloadStr);
      var cmds = runEntry(p, p.dataJson, false);
      if (cmds === null) return JSON.stringify({ error: "runtime missing" });
      return JSON.stringify({ cmds: cmds });
    } catch (e) {
      return JSON.stringify({ error: String(e && e.message ? e.message : e) });
    }
  };

  global.__zeewho_render_packed_json = function(payloadStr) {
    try {
      var p = JSON.parse(payloadStr);
      var cmds = runEntry(p, p.dataJson, true);
      if (cmds === null) return "M";
      var encoded = "P:" + JSON.stringify(cmds);
      packedCmds.length = 0;
      return encoded;
    } catch (e) {
      packedCmds.length = 0;
      return "E:" + String(e && e.message ? e.message : e);
    }
  };
})(window);
"""#
}
