// A button "Cassette" in Material Skin's player settings, under "Other settings"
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

	async function ask() {
		const r = await lmsCommand("", ["cassette", "players"]);
		ids = (r.data.result.players_loop || []).map(p => p.id);
		for (const name of ["NAME", "BUTTON"]) {
			if (!text[name]) text[name] = (await lmsCommand("", ["getstring", "PLUGIN_CASSETTE_" + name])).data.result["PLUGIN_CASSETTE_" + name];
		}
	}

	function open(d) {
		bus.$emit("dlg.open", "iframe", "/plugins/Cassette/index.html?id=" + encodeURIComponent(d.playerId), text.NAME + " \u2022 " + d.playerName, undefined, 2);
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
})();
