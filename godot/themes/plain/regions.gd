# Plain's words and flags for a game's region and languages, and its European age rating
# (`us`, `en,fr`, `ESRB:E,PEGI:7`). Flags are simple shapes, drawn from SVG once.
class_name PlainRegions
extends RefCounted

const NAMES := {
	"wor": "World", "us": "USA", "eu": "Europe", "jp": "Japan", "uk": "UK", "gb": "UK",
	"fr": "France", "de": "Germany", "es": "Spain", "it": "Italy", "nl": "Netherlands",
	"se": "Sweden", "br": "Brazil", "kr": "Korea", "au": "Australia", "cn": "China",
	"ru": "Russia", "pt": "Portugal", "ca": "Canada", "tw": "Taiwan", "asi": "Asia",
	"ame": "America", "ss": "Japan", "fi": "Finland", "dk": "Denmark", "no": "Norway",
	"pl": "Poland", "gr": "Greece", "nz": "New Zealand", "il": "Israel",
}

const LANGUAGES := {
	"en": "English", "fr": "French", "de": "German", "es": "Spanish", "it": "Italian",
	"ja": "Japanese", "jp": "Japanese", "pt": "Portuguese", "nl": "Dutch", "sv": "Swedish",
	"ru": "Russian", "ko": "Korean", "zh": "Chinese", "pl": "Polish", "da": "Danish",
	"fi": "Finnish", "no": "Norwegian", "cs": "Czech", "hu": "Hungarian", "el": "Greek",
	"tr": "Turkish", "ar": "Arabic", "he": "Hebrew", "ca": "Catalan",
}

## Each flag on a 30×20 field.
const FLAGS := {
	"us": '<rect width="30" height="20" fill="#fff"/><path fill="#b22234" d="M0 0h30v1.54H0zM0 3.08h30v1.54H0zM0 6.15h30v1.54H0zM0 9.23h30v1.54H0zM0 12.31h30v1.54H0zM0 15.38h30v1.54H0zM0 18.46h30V20H0z"/><rect width="12" height="10.77" fill="#3c3b6e"/>',
	"eu": '<rect width="30" height="20" fill="#039"/><g fill="#fc0"><circle cx="15" cy="4" r="1"/><circle cx="18" cy="4.8" r="1"/><circle cx="20.2" cy="7" r="1"/><circle cx="21" cy="10" r="1"/><circle cx="20.2" cy="13" r="1"/><circle cx="18" cy="15.2" r="1"/><circle cx="15" cy="16" r="1"/><circle cx="12" cy="15.2" r="1"/><circle cx="9.8" cy="13" r="1"/><circle cx="9" cy="10" r="1"/><circle cx="9.8" cy="7" r="1"/><circle cx="12" cy="4.8" r="1"/></g>',
	"jp": '<rect width="30" height="20" fill="#fff"/><circle cx="15" cy="10" r="6" fill="#bc002d"/>',
	"wor": '<rect width="30" height="20" fill="#2b6cb0"/><g fill="none" stroke="#fff" stroke-width="1.2"><circle cx="15" cy="10" r="7"/><ellipse cx="15" cy="10" rx="3" ry="7"/><path d="M8 10h14M9 6.5h12M9 13.5h12"/></g>',
	"fr": '<rect width="10" height="20" fill="#002395"/><rect x="10" width="10" height="20" fill="#fff"/><rect x="20" width="10" height="20" fill="#ed2939"/>',
	"it": '<rect width="10" height="20" fill="#009246"/><rect x="10" width="10" height="20" fill="#fff"/><rect x="20" width="10" height="20" fill="#ce2b37"/>',
	"de": '<rect width="30" height="6.67" fill="#000"/><rect y="6.67" width="30" height="6.67" fill="#dd0000"/><rect y="13.33" width="30" height="6.67" fill="#ffce00"/>',
	"es": '<rect width="30" height="20" fill="#aa151b"/><rect y="5" width="30" height="10" fill="#f1bf00"/>',
	"nl": '<rect width="30" height="6.67" fill="#ae1c28"/><rect y="6.67" width="30" height="6.67" fill="#fff"/><rect y="13.33" width="30" height="6.67" fill="#21468b"/>',
	"ru": '<rect width="30" height="6.67" fill="#fff"/><rect y="6.67" width="30" height="6.67" fill="#0039a6"/><rect y="13.33" width="30" height="6.67" fill="#d52b1e"/>',
	"se": '<rect width="30" height="20" fill="#006aa7"/><path fill="#fecc00" d="M9 0h4v20H9zM0 8h30v4H0z"/>',
	"fi": '<rect width="30" height="20" fill="#fff"/><path fill="#003580" d="M8 0h5v20H8zM0 7.5h30v5H0z"/>',
	"dk": '<rect width="30" height="20" fill="#c8102e"/><path fill="#fff" d="M9 0h3v20H9zM0 8.5h30v3H0z"/>',
	"no": '<rect width="30" height="20" fill="#ba0c2f"/><path fill="#fff" d="M8 0h5v20H8zM0 7.5h30v5H0z"/><path fill="#00205b" d="M9.25 0h2.5v20h-2.5zM0 8.75h30v2.5H0z"/>',
	"uk": '<rect width="30" height="20" fill="#012169"/><path stroke="#fff" stroke-width="4" d="M0 0l30 20M30 0L0 20"/><path stroke="#c8102e" stroke-width="1.6" d="M0 0l30 20M30 0L0 20"/><path stroke="#fff" stroke-width="6" d="M15 0v20M0 10h30"/><path stroke="#c8102e" stroke-width="3.4" d="M15 0v20M0 10h30"/>',
	"br": '<rect width="30" height="20" fill="#009c3b"/><path fill="#ffdf00" d="M15 2.5L27 10 15 17.5 3 10z"/><circle cx="15" cy="10" r="4.2" fill="#002776"/>',
	"kr": '<rect width="30" height="20" fill="#fff"/><path fill="#cd2e3a" d="M10 10a5 5 0 0 1 10 0z"/><path fill="#0047a0" d="M10 10a5 5 0 0 0 10 0z"/><g stroke="#000" stroke-width="1"><path d="M4 4.5l3 -2M5 6l3-2M6 7.5l3-2M21 15.5l3-2M22 17l3-2M23 18.5l3-2M4 15.5l3 2M5 14l3 2M6 12.5l3 2M21 4.5l3 2M22 3l3 2M23 1.5l3 2"/></g>',
	"au": '<rect width="30" height="20" fill="#012169"/><path stroke="#fff" stroke-width="2" d="M0 0l15 10M15 0L0 10"/><path stroke="#fff" stroke-width="3" d="M7.5 0v10M0 5h15"/><path stroke="#c8102e" stroke-width="1.6" d="M7.5 0v10M0 5h15"/><g fill="#fff"><circle cx="7.5" cy="15" r="1.6"/><circle cx="23" cy="4" r="1"/><circle cx="20" cy="9" r="1"/><circle cx="26" cy="8" r="1"/><circle cx="23" cy="16" r="1.1"/></g>',
	"cn": '<rect width="30" height="20" fill="#de2910"/><path fill="#ffde00" d="M5 2.5l1.2 3.6H10L6.9 8.3 8.1 12 5 9.7 1.9 12l1.2-3.7L0 6.1h3.8z"/>',
	"pt": '<rect width="12" height="20" fill="#006600"/><rect x="12" width="18" height="20" fill="#ff0000"/><circle cx="12" cy="10" r="4" fill="#ffcc00"/>',
	"ca": '<rect width="30" height="20" fill="#fff"/><rect width="7.5" height="20" fill="#d52b1e"/><rect x="22.5" width="7.5" height="20" fill="#d52b1e"/><path fill="#d52b1e" d="M15 4l1.5 3 2-1-1 5 2-1 .5 2-3 .5.5 2.5h-2l.5-2.5-3-.5.5-2 2 1-1-5 2 1z"/>',
	"pl": '<rect width="30" height="10" fill="#fff"/><rect y="10" width="30" height="10" fill="#dc143c"/>',
	"gr": '<rect width="30" height="20" fill="#0d5eaf"/><path fill="#fff" d="M0 2.2h30v2.2H0zM0 6.7h30v2.2H0zM0 11.1h30v2.2H0zM0 15.6h30v2.2H0z"/><rect width="11" height="11" fill="#0d5eaf"/><path fill="#fff" d="M4.4 0h2.2v11H4.4zM0 4.4h11v2.2H0z"/>',
}
const SAME_FLAG := {"gb": "uk", "ss": "jp", "ame": "us"}

static var _flags := {}


## A region's name: `USA` for `us`; its code, upper case, where it is not known.
static func name_of(code) -> String:
	return NAMES.get(str(code), str(code).to_upper())


## A region's flag, drawn once; null where it has none (`asi`, a code not known).
static func flag(code) -> Texture2D:
	var key: String = SAME_FLAG.get(str(code), str(code))
	if not FLAGS.has(key):
		return null
	if not _flags.has(key):
		var svg := '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 30 20" width="30" height="20">%s<rect width="30" height="20" fill="none" stroke="#000" stroke-opacity=".25"/></svg>' % FLAGS[key]
		var image := Image.new()
		image.load_svg_from_string(svg, 2.0)
		_flags[key] = ImageTexture.create_from_image(image)
	return _flags[key]


## Languages as words: `English, French, German`; past three, `English, French +4`.
static func languages(codes: Array) -> String:
	var words: Array[String] = []
	for code in codes:
		var word: String = LANGUAGES.get(str(code), str(code).to_upper())
		if not words.has(word):
			words.append(word)
	if words.size() > 3:
		return "%s, %s +%d" % [words[0], words[1], words.size() - 2]
	return ", ".join(words)


## Each board's ratings as the European (PEGI) age they are most like; boards in the order they are
## looked at where a game has no PEGI rating, Europe's first.
const PEGI_LIKE := {
	"USK": {"0": 3, "6": 7, "12": 12, "16": 16, "18": 18},
	"BBFC": {"U": 3, "PG": 7, "12": 12, "15": 16, "18": 18},
	"ESRB": {"EC": 3, "KA": 3, "K-A": 3, "E": 3, "E10+": 7, "T": 12, "M": 16, "AO": 18},
	"ACB": {"G": 3, "PG": 7, "M": 12, "MA15+": 16, "R18+": 18},
	"CERO": {"A": 3, "FREE": 3, "ALL": 3, "B": 12, "C": 16, "D": 18, "Z": 18},
	"CLASSIND": {"L": 3, "10": 7, "12": 12, "14": 16, "16": 16, "18": 18},
	"GRAC": {"ALL": 3, "12": 12, "15": 16, "18": 18},
}
const PEGI_AGES := [3, 7, 12, 16, 18]

## A game's European age rating from its ratings (`ESRB:E,PEGI:7`): `{age, from}`, `from` empty
## where it is PEGI's own and the board and rating it is worked out from (`ESRB E`) where not;
## empty where none is understood.
static func pegi(ratings: String) -> Dictionary:
	var by_board := {}
	for pair in ratings.split(",", false):
		var bits := pair.split(":", false)
		if bits.size() == 2:
			by_board[bits[0].strip_edges().to_upper()] = bits[1].strip_edges().to_upper()
	var own_rating: String = by_board.get("PEGI", "").trim_suffix("+")
	if own_rating.is_valid_int():
		var own := int(own_rating)
		for age in PEGI_AGES:
			if own <= age:
				return {"age": age, "from": ""}
	for board in PEGI_LIKE:
		if by_board.has(board) and PEGI_LIKE[board].has(by_board[board]):
			return {"age": PEGI_LIKE[board][by_board[board]], "from": "%s %s" % [board, by_board[board]]}
	return {}


## The colour of a European age's badge: green to 7, amber to 16, red at 18.
static func pegi_colour(age: int) -> Color:
	if age <= 7:
		return Color("#5aa832")
	if age <= 16:
		return Color("#ef9200")
	return Color("#d71920")
