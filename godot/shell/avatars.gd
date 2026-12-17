# Users' pictures: Forma's own, in shell/avatars (one SVG each, drawn for Forma). A user stores
# one by name (Core.user_avatar); one who has not chosen yet has one picked by their id, so
# every user has a picture.
class_name Avatars
extends RefCounted

const DIR := "res://shell/avatars"

static var _names: Array[String] = []
static var _textures := {}


## Every picture's name, in order.
static func names() -> Array[String]:
	if _names.is_empty():
		# Kept as they are (importer "keep"), so each is drawn sharp at any size. An exported
		# pack lists them by their `.import` files only (`cat.svg.import`): both are read.
		for file in DirAccess.get_files_at(DIR):
			var svg := file.trim_suffix(".import")
			if svg.ends_with(".svg") and not svg.get_basename() in _names:
				_names.append(svg.get_basename())
		_names.sort()
	return _names


## The user's picture's name: theirs, else one picked by their id.
static func of(user: Dictionary) -> String:
	var chosen = user.get("avatar")
	if chosen is String and chosen in names():
		return chosen
	var all := names()
	return all[int(user.get("id", 1)) * 7 % all.size()] if not all.is_empty() else ""


## A picture `size` pixels wide, drawn once from its SVG at that size.
static func texture(name: String, size: int) -> Texture2D:
	var key := "%s %d" % [name, size]
	if not _textures.has(key):
		var file := FileAccess.open("%s/%s.svg" % [DIR, name], FileAccess.READ)
		if file == null:
			return null
		var image := Image.new()
		image.load_svg_from_string(file.get_as_text(), size / 256.0)
		_textures[key] = ImageTexture.create_from_image(image)
	return _textures[key]


## Lets the pictures go: textures kept in a static past the end crash Godot on its way out.
static func forget() -> void:
	_textures.clear()


## The first picture no other user has, for a new one.
static func free_one(users: Array) -> String:
	var taken := users.map(func(u: Dictionary) -> String: return of(u))
	for name in names():
		if not name in taken:
			return name
	return names()[users.size() % names().size()]
