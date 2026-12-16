class_name PathGrid
extends RefCounted

## A* 寻路。参考 04 文档「难点二」：8 方向 + 二叉堆 + 代数数组复用。
## 小地图（48x32）够用，重点是接口对，以后换 chunk 区域图不用改调用方。

const W := Terrain.W
const H := Terrain.H

var _blocked := PackedByteArray()
var _g := PackedFloat32Array()
var _f := PackedFloat32Array()
var _from := PackedInt32Array()
var _stamp := PackedInt32Array()
var _closed := PackedByteArray()
var _epoch := 0

const DIRS := [
	Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1),
	Vector2i(1, 1), Vector2i(1, -1), Vector2i(-1, 1), Vector2i(-1, -1),
]
const COST := [1.0, 1.0, 1.0, 1.0, 1.41421356, 1.41421356, 1.41421356, 1.41421356]


func _init() -> void:
	var n := W * H
	_blocked.resize(n)
	_g.resize(n)
	_f.resize(n)
	_from.resize(n)
	_stamp.resize(n)
	_closed.resize(n)


## 会挡路的建筑（其余一律可走）。
##
## **为什么用白名单而不是「默认挡路」**：床和田要能走上去（睡觉/耕作），
## 果园和孵化器也要能站上去操作。默认挡路会让这些交互全部失效，
## 而漏掉一个新建筑最多只是「能穿过它」——后者是视觉瑕疵，前者是功能坏掉。
##
## 第二批建筑的取舍：
##   - `shop` / `big_chest` / `gym`：实心柜台/柜子/房子，挡
##   - `brazier`：一盆火，挡（顺便防止伙伴站在火里）
##   - `well`：石圈，挡（但 2×2 全挡会让它变成一堵墙，所以只挡**原点格**，
##     让伙伴能从旁边绕过去打水 —— 见下面的 `_blocks_origin_only`）
##   - `arena`：沙地擂台，**不挡**（伙伴可以走进去，视觉上更自然）
const BLOCKING_IDS := ["chest", "table", "chair", "flowerpot", "shop", "big_chest", "gym", "brazier"]

## 只挡原点格的建筑（大件但需要留出通路）。
const BLOCKING_ORIGIN_ONLY := ["well"]


func rebuild(terrain: Terrain, buildings: Dictionary) -> void:
	for i in W * H:
		_blocked[i] = 0
	for y in H:
		for x in W:
			var i := y * W + x
			if not terrain.is_walkable(x, y):
				_blocked[i] = 1
	for cell in buildings.keys():
		var b: Dictionary = buildings[cell]
		var id: String = b.get("id", "")
		if id in BLOCKING_IDS:
			_blocked[cell.y * W + cell.x] = 1
		elif id in BLOCKING_ORIGIN_ONLY:
			# 多格建筑只在原点格那一个格子登记「cell == 自己」，
			# 其余格子共享同一个字典但 cell 字段不同 —— 靠这个区分。
			if Vector2i(b.get("cell", Vector2i(-1, -1))) == cell:
				_blocked[cell.y * W + cell.x] = 1


func set_blocked(x: int, y: int, v: bool) -> void:
	if x < 0 or y < 0 or x >= W or y >= H:
		return
	_blocked[y * W + x] = 1 if v else 0


func is_blocked(x: int, y: int) -> bool:
	if x < 0 or y < 0 or x >= W or y >= H:
		return true
	return _blocked[y * W + x] == 1


func _h(a: int, b: int) -> float:
	var ax := a % W
	var ay := a / W
	var bx := b % W
	var by := b / W
	var dx := absi(ax - bx)
	var dy := absi(ay - by)
	return float(maxi(dx, dy)) + 0.41421356 * float(mini(dx, dy))


## 返回格子路径（不含起点）。无路返回空数组。
func find_path(start: Vector2i, goal: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if not _ok(start.x, start.y) or not _ok(goal.x, goal.y):
		return out
	if start == goal:
		return out
	var s := start.y * W + start.x
	var g := goal.y * W + goal.x
	if _blocked[g] == 1:
		# 目标被挡：找最近的可达邻格
		var alt := -1
		for d in DIRS:
			var c: Vector2i = goal + d
			if _ok(c.x, c.y) and _blocked[c.y * W + c.x] == 0:
				alt = c.y * W + c.x
				break
		if alt < 0:
			return out
		g = alt

	_epoch += 1
	var open: Array[int] = [s]
	_stamp[s] = _epoch
	_g[s] = 0.0
	_f[s] = _h(s, g)
	_from[s] = -1
	_closed[s] = 0

	var guard := 0
	while not open.is_empty():
		guard += 1
		if guard > 20000:
			break
		# 取出 f 最小者（小数组线性取最小，48x32 足够快）
		var best := 0
		for i in range(1, open.size()):
			if _f[open[i]] < _f[open[best]]:
				best = i
		var cur := open[best]
		open.remove_at(best)
		if cur == g:
			# 回溯
			var node := cur
			while node != s and node >= 0:
				out.push_front(Vector2i(node % W, node / W))
				node = _from[node]
			return out
		_closed[cur] = 1
		var cx := cur % W
		var cy := cur / W
		for k in DIRS.size():
			var d: Vector2i = DIRS[k]
			var nx := cx + d.x
			var ny := cy + d.y
			if nx < 0 or ny < 0 or nx >= W or ny >= H:
				continue
			var ni := ny * W + nx
			if _blocked[ni] == 1:
				continue
			# 斜向不允许切角
			if d.x != 0 and d.y != 0:
				if _blocked[cy * W + nx] == 1 or _blocked[ny * W + cx] == 1:
					continue
			var tentative: float = _g[cur] + COST[k]
			if _stamp[ni] != _epoch:
				_stamp[ni] = _epoch
				_g[ni] = tentative
				_f[ni] = tentative + _h(ni, g)
				_from[ni] = cur
				_closed[ni] = 0
				open.append(ni)
			elif _closed[ni] == 0 and tentative < _g[ni]:
				_g[ni] = tentative
				_f[ni] = tentative + _h(ni, g)
				_from[ni] = cur
	return out


func _ok(x: int, y: int) -> bool:
	return x >= 0 and y >= 0 and x < W and y < H
