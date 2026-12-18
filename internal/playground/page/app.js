"use strict";
(function () {
  var data = JSON.parse(document.getElementById("playground-data").textContent);
  var STEP_MS = 700;
  var $ = function (id) { return document.getElementById(id); };
  var el = function (tag, cls, text) {
    var n = document.createElement(tag);
    if (cls) n.className = cls;
    if (text !== undefined) n.textContent = text;
    return n;
  };
  var state = { prog: 0, frame: 0, path: "", playing: false, timer: 0, tab: "md" };

  function program() { return data.programs[state.prog]; }
  function frame() { return program().frames[state.frame]; }
  function pad(n) { return "#" + String(n).padStart(4, "0"); }

  // ---- Markdown preview: the subset gnomd and the realm emit ----------
  var ENTITIES = { "&lt;": "<", "&gt;": ">", "&amp;": "&", "&quot;": "\"" };
  function decode(s) { return s.replace(/&(lt|gt|amp|quot);/g, function (m) { return ENTITIES[m]; }); }

  // inline turns one run of Markdown into nodes, appended to parent.
  function inline(src, parent) {
    var buf = "";
    function flush() { if (buf) { parent.appendChild(document.createTextNode(buf)); buf = ""; } }
    var i = 0;
    while (i < src.length) {
      var c = src[i];
      if (c === "\\" && i + 1 < src.length) { buf += src[i + 1]; i += 2; continue; }
      if (c === "&") {
        var ent = /^&(lt|gt|amp|quot);/.exec(src.slice(i, i + 6));
        if (ent) { buf += ENTITIES[ent[0]]; i += ent[0].length; continue; }
      }
      if (c === "\n") {
        var hard = / {2}$/.test(buf);
        buf = buf.replace(/ +$/, "");
        flush();
        parent.appendChild(hard ? el("br") : document.createTextNode(" "));
        i++; continue;
      }
      if (c === "`") {
        var end = src.indexOf("`", i + 1);
        if (end > i) { flush(); parent.appendChild(el("code", "", decode(src.slice(i + 1, end)))); i = end + 1; continue; }
      }
      if (c === "*" && src[i + 1] === "*") {
        var close = findClose(src, "**", i + 2);
        if (close > 0) { flush(); var b = el("strong"); inline(src.slice(i + 2, close), b); parent.appendChild(b); i = close + 2; continue; }
      }
      if (c === "*") {
        var e = findClose(src, "*", i + 1);
        if (e > 0) { flush(); var em = el("em"); inline(src.slice(i + 1, e), em); parent.appendChild(em); i = e + 1; continue; }
      }
      if ((c === "!" && src[i + 1] === "[") || c === "[") {
        var img = c === "!";
        var link = parseLink(src, img ? i + 1 : i);
        if (link) { flush(); parent.appendChild(img ? image(link) : anchor(link)); i = link.end; continue; }
      }
      buf += c; i++;
    }
    flush();
  }
  function findClose(src, mark, from) {
    for (var j = from; j < src.length; j++) {
      if (src[j] === "\\") { j++; continue; }
      if (src.startsWith(mark, j)) return j;
    }
    return -1;
  }
  function parseLink(src, at) {
    var close = findClose(src, "]", at + 1);
    if (close < 0 || src[close + 1] !== "(") return null;
    var end = src.indexOf(")", close + 2);
    if (end < 0) return null;
    return { text: src.slice(at + 1, close), url: src.slice(close + 2, end), end: end + 1 };
  }
  function image(link) {
    if (!/^data:image\/svg\+xml[;,]/.test(link.url)) return el("span", "md-link", "[image: " + decode(link.text) + "]");
    var n = el("img", "md-img");
    var alt = el("span");
    inline(link.text, alt);
    n.alt = alt.textContent;
    n.src = link.url;
    return n;
  }
  function anchor(link) {
    var m = /^\?tab=(\d+)$/.exec(link.url);
    if (m) {
      var btn = el("button", "md-tablink");
      btn.type = "button";
      inline(link.text, btn);
      btn.addEventListener("click", function () { state.path = link.url; draw(); $("panel-preview").focus(); });
      return btn;
    }
    if (/^https?:\/\//i.test(link.url)) {
      var a = el("a");
      a.href = link.url; a.rel = "noopener noreferrer";
      inline(link.text, a);
      return a;
    }
    var span = el("span", "md-link");
    span.title = "realm path " + link.url;
    inline(link.text, span);
    return span;
  }

  function attrs(line) {
    var out = {}, re = /([a-z]+)="([^"]*)"/g, m;
    while ((m = re.exec(line))) out[m[1]] = decode(m[2]);
    return out;
  }
  function form(exec, lines) {
    var box = el("div", "md-form");
    box.setAttribute("role", "group");
    box.setAttribute("aria-label", "Form preview, not interactive: calls " + exec);
    box.appendChild(el("span", "md-form-head", "gno-form · calls " + exec));
    lines.forEach(function (l) {
      var a = attrs(l);
      if (/^\s*<gno-input name="id"/.test(l)) { box.appendChild(field(a.description || "id", "id " + (a.value || ""), true)); return; }
      if (/^\s*<gno-input/.test(l)) { box.appendChild(field("text", a.value || a.placeholder || "", !a.value)); return; }
      if (/^\s*<gno-select/.test(l)) {
        var opt = field("option", a.value || "", false), box2 = opt.lastChild, dot = el("span", "", a.selected ? "● " : "○ ");
        dot.setAttribute("aria-hidden", "true");
        box2.insertBefore(dot, box2.firstChild);
        if (a.selected) box2.appendChild(el("span", "sr-only", " (selected)"));
        box.appendChild(opt);
      }
    });
    box.appendChild(el("span", "md-submit", exec));
    return box;
  }
  function field(name, value, muted) {
    var f = el("div", "md-field");
    f.appendChild(el("span", "md-field-name", name));
    f.appendChild(el("span", "md-box" + (muted ? " placeholder" : ""), value));
    return f;
  }
  function table(rows) {
    var split = function (r) {
      var cells = [], cur = "", s = r.trim().replace(/^\|/, "").replace(/\|$/, "");
      for (var i = 0; i < s.length; i++) {
        if (s[i] === "\\" && i + 1 < s.length) { cur += s[i] + s[i + 1]; i++; continue; }
        if (s[i] === "|") { cells.push(cur.trim()); cur = ""; continue; }
        cur += s[i];
      }
      cells.push(cur.trim());
      return cells;
    };
    var box = el("div", "md-table-box"), t = el("table", "md-table"), head = el("thead"), body = el("tbody"), tr = el("tr");
    split(rows[0]).forEach(function (c) { var th = el("th"); th.scope = "col"; inline(c, th); tr.appendChild(th); });
    head.appendChild(tr);
    rows.slice(2).forEach(function (r) {
      var row = el("tr");
      split(r).forEach(function (c) { var td = el("td"); inline(c, td); row.appendChild(td); });
      body.appendChild(row);
    });
    t.appendChild(head); t.appendChild(body); box.appendChild(t);
    box.tabIndex = 0;
    box.setAttribute("role", "region");
    box.setAttribute("aria-label", "Table from the page, scrolls sideways");
    return box;
  }
  function quote(lines) {
    var body = lines.map(function (l) { return l.replace(/^> ?/, ""); });
    var kind = /^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]$/.exec(body[0]);
    var box = el("div", kind ? "md-alert " + kind[1].toLowerCase() : "md-quote");
    if (kind) { box.appendChild(el("span", "md-alert-title", kind[1].charAt(0) + kind[1].slice(1).toLowerCase())); body = body.slice(1); }
    blocks(body, 0, null, box);
    return box;
  }

  var STARTS = /^(#{1,6} |<gno-|<\/gno-|> |>$|\| |- |---$|```)/;
  // blocks parses lines from i until a line in stop, into parent; it
  // returns where it stopped.
  function blocks(lines, i, stop, parent) {
    while (i < lines.length) {
      var line = lines[i];
      if (stop && stop.indexOf(line) >= 0) return i;
      if (line.trim() === "") { i++; continue; }
      var h = /^(#{1,6}) (.*)$/.exec(line);
      if (h) {
        // Offset below the page's h1 and the pane's h2.
        var hn = el("p", "md-h md-h" + h[1].length);
        hn.setAttribute("role", "heading");
        hn.setAttribute("aria-level", String(Math.min(h[1].length + 2, 6)));
        inline(h[2], hn); parent.appendChild(hn); i++; continue;
      }
      if (line === "<gno-columns>") {
        var cols = el("div", "md-columns");
        i++;
        while (i < lines.length && lines[i] !== "</gno-columns>") {
          var col = el("div", "md-col");
          i = blocks(lines, i, ["<gno-columns-sep />", "</gno-columns>"], col);
          cols.appendChild(col);
          if (lines[i] === "<gno-columns-sep />") i++;
        }
        parent.appendChild(cols); i++; continue;
      }
      if (line === "<gno-frame>") {
        var fr = el("div", "md-frame");
        i = blocks(lines, i + 1, ["</gno-frame>"], fr);
        parent.appendChild(fr); i++; continue;
      }
      var fm = /^<gno-form exec="(\w+)">$/.exec(line);
      if (fm) {
        var body = [];
        for (i++; i < lines.length && lines[i] !== "</gno-form>"; i++) body.push(lines[i]);
        parent.appendChild(form(fm[1], body)); i++; continue;
      }
      if (line.startsWith("```")) {
        var code = [];
        for (i++; i < lines.length && !lines[i].startsWith("```"); i++) code.push(lines[i]);
        parent.appendChild(el("pre", "code", code.join("\n"))); i++; continue;
      }
      if (line === "---") { parent.appendChild(el("hr")); i++; continue; }
      if (/^>( |$)/.test(line)) {
        var q = [];
        while (i < lines.length && /^>( |$)/.test(lines[i])) q.push(lines[i++]);
        parent.appendChild(quote(q)); continue;
      }
      if (line.startsWith("| ")) {
        var rows = [];
        while (i < lines.length && lines[i].startsWith("|")) rows.push(lines[i++]);
        parent.appendChild(table(rows)); continue;
      }
      if (line.startsWith("- ")) {
        var ul = el("ul");
        while (i < lines.length && lines[i].startsWith("- ")) { var li = el("li"); inline(lines[i++].slice(2), li); ul.appendChild(li); }
        parent.appendChild(ul); continue;
      }
      var para = [line];
      for (i++; i < lines.length && lines[i].trim() !== "" && !STARTS.test(lines[i]) && !(stop && stop.indexOf(lines[i]) >= 0); i++) para.push(lines[i]);
      var p = el("p");
      inline(para.join("\n"), p);
      parent.appendChild(p);
    }
    return i;
  }

  // ---- Page state ----------------------------------------------------
  function view() {
    var views = frame().views;
    for (var k = 0; k < views.length; k++) if (views[k].path === state.path) return views[k];
    state.path = "";
    return views[0];
  }

  function drawSource() {
    var p = program(), f = frame(), pre = $("source");
    // Offsets in UTF-16 units: frame.start counts bytes.
    var before = p.chunks.slice(0, state.frame).join("");
    var mark = el("mark", "", p.chunks[state.frame]);
    pre.replaceChildren(document.createTextNode(before), mark);
    if (!f.ended) pre.appendChild(el("span", "caret"));
    pre.scrollTop = Math.max(0, mark.offsetTop - pre.offsetTop - pre.clientHeight / 2);
  }

  // buildTx makes the log once per program; drawTx only updates it, so a
  // focused entry keeps its focus.
  var txProg = -1;
  function buildTx() {
    var p = program(), list = $("txlog");
    list.replaceChildren();
    p.frames.forEach(function (f, i) {
      var li = el("li"), b = el("button", "tx");
      b.type = "button";
      b.appendChild(el("span", "tx-height", pad(f.height)));
      b.appendChild(el("span", "sr-only", " Append, "));
      var chunk = el("span", "tx-chunk", p.chunks[i].replace(/\n/g, "⏎ "));
      chunk.setAttribute("aria-hidden", "true");
      b.appendChild(chunk);
      b.appendChild(el("span", "tx-bytes", f.bytes + " B"));
      b.appendChild(el("span", "sr-only tx-state", ""));
      b.addEventListener("click", function () { stop(); state.frame = i; draw(true); });
      li.appendChild(b);
      list.appendChild(li);
    });
    list.appendChild(el("li", "tx-end"));
    txProg = state.prog;
  }
  function drawTx() {
    if (txProg !== state.prog) buildTx();
    var p = program(), list = $("txlog"), items = list.children, current = null;
    for (var i = 0; i < p.frames.length; i++) {
      var b = items[i].firstChild, future = i > state.frame;
      b.classList.toggle("future", future);
      b.querySelector(".tx-state").textContent = future ? ", not landed yet" : ", landed";
      if (i === state.frame) { b.setAttribute("aria-current", "step"); current = b; } else b.removeAttribute("aria-current");
    }
    var last = p.frames[p.frames.length - 1];
    items[p.frames.length].textContent = state.frame === p.frames.length - 1 ? "then End · stream complete · " + last.total + " B" : "End not sent yet";
    // Keep the current entry in view inside the list, without moving the page.
    if (current && list.scrollHeight > list.clientHeight) {
      var top = current.offsetTop - list.offsetTop;
      if (top < list.scrollTop || top + current.offsetHeight > list.scrollTop + list.clientHeight) list.scrollTop = top - list.clientHeight / 2;
    }
  }

  // announce says the state in the live region: on every manual change,
  // but during Play only when it starts, pauses or ends.
  function draw(announce) {
    var p = program(), f = frame(), v = view(), n = p.frames.length;
    drawSource();
    $("origin").textContent = p.origin;
    $("markdown").textContent = v.markdown;
    $("render-path").textContent = "Render(\"" + v.path + "\")";
    var preview = $("preview");
    preview.replaceChildren();
    blocks(v.markdown.split("\n"), 0, null, preview);
    var h = $("ticker-height");
    h.textContent = pad(f.height);
    h.classList.remove("tick"); void h.offsetWidth; h.classList.add("tick");
    $("ticker-tx").textContent = "Append · " + f.bytes + " B" + (f.ended ? " · End" : "");
    $("ticker-state").textContent = state.playing ? "Streaming" : f.ended ? "Stream ended" : "Paused";
    $("live-dot").classList.toggle("on", state.playing);
    var status = "Chunk " + f.height + " of " + n + " · " + f.elements + " components drawn" +
      (f.problems ? " · " + f.problems + " problem(s) shown" : "") + " · " + (f.ended ? "stream ended" : "streaming");
    $("progress").textContent = status;
    if (announce) $("announce").textContent = p.title + ": " + (state.playing ? "playing, " : "") + status;
    $("progress-bar").max = n;
    $("progress-bar").value = f.height;
    $("play").textContent = state.playing ? "Pause" : f.ended ? "Replay" : "Play";
    if (f.ended && document.activeElement === $("step")) $("play").focus();
    $("step").disabled = f.ended;
    drawTx();
  }

  function stop() { state.playing = false; clearTimeout(state.timer); }
  function tick() {
    if (state.frame >= program().frames.length - 1) { stop(); draw(true); return; }
    state.frame++;
    draw(frame().ended);
    state.timer = setTimeout(tick, STEP_MS);
  }
  $("play").addEventListener("click", function () {
    if (state.playing) { stop(); draw(true); return; }
    if (frame().ended) state.frame = 0;
    state.playing = true;
    draw(true);
    state.timer = setTimeout(tick, STEP_MS);
  });
  $("step").addEventListener("click", function () {
    stop();
    if (state.frame < program().frames.length - 1) state.frame++;
    draw(true);
  });
  $("reset").addEventListener("click", function () { stop(); state.frame = 0; state.path = ""; draw(true); });
  $("program").addEventListener("change", function (e) {
    stop();
    state.prog = Number(e.target.value);
    state.frame = program().frames.length - 1;
    state.path = "";
    draw(true);
  });

  // Tabs: arrow keys move between them (WAI-ARIA tabs pattern).
  var tabs = [$("tab-md"), $("tab-preview")];
  function select(t) {
    tabs.forEach(function (x) {
      var on = x === t;
      x.setAttribute("aria-selected", on ? "true" : "false");
      x.tabIndex = on ? 0 : -1;
      $(x.getAttribute("aria-controls")).hidden = !on;
    });
  }
  tabs.forEach(function (t, i) {
    t.addEventListener("click", function () { select(t); });
    t.addEventListener("keydown", function (e) {
      var next = e.key === "ArrowRight" ? 1 : e.key === "ArrowLeft" ? -1 : 0;
      if (e.key === "Home") next = -i;
      if (e.key === "End") next = tabs.length - 1 - i;
      if (!next && e.key !== "Home") return;
      e.preventDefault();
      var to = tabs[(i + next + tabs.length) % tabs.length];
      select(to); to.focus();
    });
  });

  state.frame = program().frames.length - 1;
  draw();
})();
