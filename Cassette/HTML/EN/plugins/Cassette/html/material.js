// 1. Choosing what a preset key plays, in Material's own browsing (below).
// 2. A button "Cassette" in Material Skin's player settings, under "Other settings"
// and above "Configuration", for players with the Cassette applet.
//
// Loaded by Material itself (registerPluginJS in Plugin.pm). Material has no slot
// for a plugin's page there, so the button is put into the open dialog, as a copy
// of one of its own. Should a later Material look different, there is no button;
// the page stays under "Extra settings".
"use strict";
(() => {
	if (typeof bus === "undefined" || typeof lmsCommand === "undefined") return;

	const text = {};
	let ids = [], watched;

	// The part of Material that holds the dialog's data
	const dialog = () => {
		for (let e = document.getElementById("player-settings"); e; e = e.parentElement) {
			for (let v = e.__vue__; v; v = v.$parent) if (v.playerId !== undefined && v.playerName !== undefined) return v;
		}
	};

	const lyrion = async (...cmd) => (await lmsCommand("", cmd)).data.result || {};
	const words = names => Promise.all(names.map(async name => {
		if (!text[name]) text[name] = (await lyrion("getstring", "PLUGIN_CASSETTE_" + name))["PLUGIN_CASSETTE_" + name];
	}));

	async function ask() {
		ids = ((await lyrion("cassette", "players")).players_loop || []).map(p => p.id);
		await words(["NAME", "BUTTON"]);
	}

	const PAGE = "/plugins/Cassette/index.html?id=";
	function open(d) {
		bus.$emit("dlg.open", "iframe", PAGE + encodeURIComponent(d.playerId), text.NAME + " \u2022 " + d.playerName, undefined, 2);
	}

	function place(d) {
		document.getElementById("cassette-button")?.remove();
		const rows = [...document.querySelectorAll("#player-settings .other-setting")];
		const icon = r => r.querySelector(".v-icon")?.textContent.trim();
		const model = rows.find(r => icon(r) === "hotel");              // "Sleep"
		if (!ids.includes(d.playerId) || !model) return;
		const row = model.cloneNode(true), button = row.querySelector("button"), sign = row.querySelector(".v-icon");
		row.id = "cassette-button";
		sign.textContent = "voicemail";                                  // two reels
		sign.parentNode.replaceChildren(sign, text.NAME);
		row.querySelector(".v-list__tile__sub-title").textContent = text.BUTTON;
		button.addEventListener("click", () => open(d));
		const config = rows.find(r => icon(r) === "build");
		const last = rows.filter(r => !r.querySelector("[id$=-ps-plugin]")).pop();
		if (config) config.before(row); else last.after(row);
	}

	bus.$on("dlg.open", async name => {
		if (name !== "playersettings") return;
		try {
			await ask();
			for (let n = 0; n < 30 && !document.querySelector("#player-settings .other-setting"); n++) await new Promise(ok => setTimeout(ok, 100));
			const d = dialog();
			if (!d) return;
			if (watched !== d) {                      // another player chosen, or a row that comes later
				watched = d;
				d.$watch(() => [d.playerId, d.playerLink, d.unlockAll].join(), () => d.$nextTick(() => place(d)));
			}
			place(d);
		} catch (e) { console.warn("Cassette button:", e); }
	});

	// Choosing for a preset key. The page calls cassetteChoose and is closed; Material's
	// browsing opens, with a strip over its top bar. A tap on an album, a playlist, a song
	// or a station saves it, everything else opens as always; then the page comes back.
	// For this the browse view's own functions are replaced until it is over.
	let choosing = null;        // { playerId, playerName, key, name, view, own, strip, busy }

	function browseView(v) {
		if (v.fetchItems && v.click && v.itemMenu && v.itemAction && v.goHome) return v;
		for (const c of v.$children) {
			const found = browseView(c);
			if (found) return found;
		}
	}

	// What an item plays, as "Add to favourites" would keep it; nothing for folders, artists and the like
	function address(item) {
		if (!item || item.header || item.isFavFolder || item.type === "extra") return;
		const id = String(item.id ?? "").split("@idx")[0];
		if (/^(album|track)_id:/.test(id)) return { id };
		const i = { ...item };
		updateItemFavorites(i);                                            // fills in favUrl
		const url = i.presetParams?.favorites_url || i.favUrl || i.url, type = i.presetParams?.favorites_type || i.type;
		if (typeof url !== "string" || /^https?:\/\/[^/]*\bmysqueezebox\.com\b/.test(url)) return;     // old favourites: that service has ended
		const plays = /^(db|spotify):/.test(url) ? /^(db:(album|playlist|track)\.|spotify:\/*(album|playlist|track):)/.test(url)
			: /^file:/.test(url) || /^[a-z][a-z0-9+.-]*:/i.test(url) && i.type !== "link" && (type === "audio" || !!i.isPinned && !type);
		return plays ? { url, name: i.presetParams?.favorites_title || i.favTitle || i.origTitle || i.title } : undefined;
	}

	// Songs and albums of the library by Lyrion's own word: Material adds the year or the number to the title
	async function exact(a) {
		if (!a.id) return a;
		if (a.id.startsWith("album_id:")) {
			const r = ((await lyrion("albums", 0, 1, a.id, "tags:l")).albums_loop || [])[0];
			return r && { url: r.favorites_url, name: r.album };
		}
		const r = Object.assign({}, ...((await lyrion("songinfo", 0, 20, a.id, "tags:u")).songinfo_loop || []));
		return { url: r.url, name: r.title };
	}

	const plain = name => { const e = document.createElement("div"); e.textContent = name; return e.innerHTML; };
	const fill = (t, by) => t.replace("%1", () => by);
	const label = c => `#${c.key} (${c.name})`;

	async function pick(a) {
		const c = choosing;
		if (c.busy) return;
		c.busy = true;
		try {
			const it = await exact(a);
			if (!it?.url || !it.name) throw new Error("no address");
			const clean = a.id || typeof stripLinkTags !== "function" ? it.name : stripLinkTags(it.name);
			const was = ((await lyrion("cassette", "presets", "player:" + c.playerId)).presets_loop || []).find(x => +x.key === c.key)?.name;
			if (choosing !== c) return;
			if (was && !await confirm([fill(text.PRE_ASK, label(c)), "", fill(text.PRE_NOW, plain(was)), fill(text.PRE_NEW, plain(clean))].join("<br>"), text.PRE_REPLACE)) return;
			if (choosing !== c) return;
			await lyrion("cassette", "setpreset", "player:" + c.playerId, "key:" + c.key, "what:choice", "url:" + it.url, "name:" + clean);
			finish(true);
		} catch (e) {
			console.warn("Cassette preset:", e);
			bus.$emit("showError", undefined, text.NOTSAVED);
		} finally { c.busy = false; }
	}

	function finish(back) {
		const c = choosing;
		if (!c) return;
		choosing = null;
		Object.assign(c.view, c.own);
		c.strip.remove();
		if (back) open(c);
	}

	function strip(c) {
		const s = document.createElement("div"), sign = document.createElement("i"), says = document.createElement("span"), b = document.createElement("b"), no = document.createElement("button");
		s.id = "cassette-choosing";
		s.style.cssText = "position:absolute;inset:0;z-index:10;box-sizing:border-box;display:flex;align-items:center;gap:12px;padding:0 8px 0 16px;background:#1f6f4a;color:#fff;font-size:16px;cursor:default";
		sign.className = "v-icon material-icons";
		sign.textContent = "voicemail";
		sign.style.color = "#fff";
		says.style.cssText = "flex:1;white-space:nowrap;overflow:hidden;text-overflow:ellipsis";
		b.textContent = label(c);
		const [before, after = ""] = text.PRE_CHOOSING.split("%1");
		says.append(before, b, after);
		no.textContent = text.PRE_CANCEL;
		no.style.cssText = "color:#fff;font-weight:500;padding:6px 12px;border:1px solid #ffffff90;border-radius:6px";
		no.addEventListener("click", () => finish(true));
		for (const e of ["click", "mousedown", "touchstart", "contextmenu"]) s.addEventListener(e, x => x.stopPropagation());
		s.append(sign, says, no);
		return s;
	}

	// Called by the page. False: not with this Material, the page then gives its hint.
	window.cassetteChoose = (playerId, playerName, key, name) => {
		const app = document.querySelector("#app")?.__vue__, view = app && browseView(app), bar = document.querySelector(".lms-toolbar");
		if (!view || !bar || typeof updateItemFavorites !== "function" || typeof confirm !== "function") return false;
		finish(false);
		words(["NAME", "NOTSAVED", ...["CHOOSING", "CANCEL", "ASK", "NOW", "NEW", "REPLACE"].map(n => "PRE_" + n)]).then(() => {
			const own = { click: view.click, itemMenu: view.itemMenu, itemAction: view.itemAction };
			const c = choosing = { playerId, playerName, key: +key, name, view, own };
			const PLAYS = new Set([PLAY_ACTION, PLAY_ALL_ACTION, INSERT_ACTION, INSERT_ALL_ACTION, ADD_ACTION, ADD_ALL_ACTION]);
			const or = (old, mine = () => true) => (...a) => {
				const item = mine(a) && address(old === own.itemAction ? a[1] : a[0]);
				return item ? void pick(item) : old.apply(view, a);
			};
			view.click = or(own.click);
			view.itemMenu = or(own.itemMenu);
			view.itemAction = or(own.itemAction, a => PLAYS.has(a[0]));      // the small play buttons on a cover
			bus.$emit("iframe-close");
			bus.$emit("closeDialog", "playersettingsplugin");
			bus.$emit("closeDialog", "playersettings");
			c.strip = strip(c);
			bar.append(c.strip);
			bus.$emit("browse-shortcut", HOME_SHORTCUT);
		}).catch(e => {
			console.warn("Cassette preset:", e);
			bus.$emit("showError", undefined, text.NOTSAVED || "Cassette");
		});
		return true;
	};
	// The page opened in another way: choosing is over
	bus.$on("dlg.open", (name, page) => { if (choosing && name === "iframe" && String(page).startsWith(PAGE)) finish(false); });
})();
