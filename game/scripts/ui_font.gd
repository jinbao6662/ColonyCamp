class_name UiFont
extends RefCounted

## 全局字体。ThemeDB.fallback_font 没有中文字形，
## 直接用它画中文会得到一串空白/黑块，所以统一从这里取。

const REG := "res://art/fonts/NotoSansSC.otf"
const BOLD := "res://art/fonts/NotoSansSC-Bold.otf"

static var _reg: Font = null
static var _bold: Font = null


static func reg() -> Font:
	if _reg == null:
		_reg = _load(REG)
	return _reg


static func bold() -> Font:
	if _bold == null:
		_bold = _load(BOLD)
	return _bold


static func _load(path: String) -> Font:
	var ff := FontFile.new()
	var ap := ProjectSettings.globalize_path(path)
	if FileAccess.file_exists(ap):
		if ff.load_dynamic_font(ap) == OK and ff.get_font_name() != "":
			return ff
	return ThemeDB.fallback_font
