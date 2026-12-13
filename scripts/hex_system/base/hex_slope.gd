class_name HexSlope
extends HexBase

enum HexEdge {
	EDGE_0,
	EDGE_1,
	EDGE_2,
	EDGE_3,
	EDGE_4,
	EDGE_5,
}

@export_group("Slope Asset Profile")
@export var asset_uphill_edge: HexEdge = HexEdge.EDGE_0
@export_range(1, 2, 1) var slope_rise_units := 1
@export_flags("EDGE_0", "EDGE_1", "EDGE_2", "EDGE_3", "EDGE_4", "EDGE_5") var connector_mask := (1 << HexEdge.EDGE_0) | (1 << HexEdge.EDGE_3)
@export_flags("EDGE_0", "EDGE_1", "EDGE_2", "EDGE_3", "EDGE_4", "EDGE_5") var navigation_only_mask := 0
@export var edge_height_offsets := PackedInt32Array([1, 0, 0, 0, 0, 0])

const EDGE_DIRECTIONS: Array[Vector3] = [
	Vector3(1.0, 0.0, 0.0),
	Vector3(0.5, 0.0, -0.8660254),
	Vector3(-0.5, 0.0, -0.8660254),
	Vector3(-1.0, 0.0, 0.0),
	Vector3(-0.5, 0.0, 0.8660254),
	Vector3(0.5, 0.0, 0.8660254),
]
const SURFACE_COLLISION_LAYER := 1 << 3
const DOWNHILL_ARROW_OUTLINE_COLOR := Color(0.96, 0.91, 0.70)
const DOWNHILL_ARROW_FILL_COLOR := Color(0.075, 0.05, 0.028)
const BLOCKED_EDGE_COLOR := Color(0.17, 0.11, 0.065)
static var _surface_collision_shape_cache: Dictionary[RID, Shape3D] = {}
static var _terrain_marking_meshes: Dictionary[Array, ArrayMesh] = {}
var _terrain_markings: MeshInstance3D

func _ready() -> void:
	super()
	_add_terrain_markings()
	_add_surface_collision()

func set_explored(b: bool) -> void:
	super(b)
	if is_instance_valid(_terrain_markings):
		_terrain_markings.visible = b

func get_uphill_edge(rotation_steps: int = 0) -> int:
	return posmod(int(asset_uphill_edge) + rotation_steps, 6)

func get_downhill_edge(rotation_steps: int = 0) -> int:
	return posmod(get_uphill_edge(rotation_steps) + 3, 6)

func get_edge_elevation_units(edge: int) -> int:
	var local_edge := _get_local_edge(edge)
	return elevation_units + _get_edge_height_offset(local_edge)

func can_traverse_edge(edge: int, method: HexInfo.TraversalTag) -> bool:
	if not is_traversable(method):
		return false
	var local_edge := _get_local_edge(edge)
	var edge_mask := 1 << local_edge
	return (connector_mask & edge_mask) != 0 or (navigation_only_mask & edge_mask) != 0

func get_surface_height_at(world_position: Vector3) -> float:
	var local_position := to_local(world_position)
	var uphill_direction := EDGE_DIRECTIONS[int(asset_uphill_edge)]
	var slope_progress := clampf((local_position.dot(uphill_direction) + 1.0) * 0.5, 0.0, 1.0)
	return global_position.y + slope_progress * float(slope_rise_units) * elevation_unit_height

func _get_rotation_steps() -> int:
	return posmod(roundi(rotation.y / (TAU / 6.0)), 6)

func _get_local_edge(world_edge: int) -> int:
	return posmod(world_edge - _get_rotation_steps(), 6)

func _get_edge_height_offset(local_edge: int) -> int:
	if local_edge < 0 or local_edge >= edge_height_offsets.size():
		return 0
	return clampi(edge_height_offsets[local_edge], 0, slope_rise_units)

func _add_terrain_markings() -> void:
	if ground_hex_mesh == null or ground_hex_mesh.mesh == null:
		return
	var mesh_to_tile := ground_hex_mesh.transform
	var parent := ground_hex_mesh.get_parent_node_3d()
	while parent != null and parent != self:
		mesh_to_tile = parent.transform * mesh_to_tile
		parent = parent.get_parent_node_3d()
	var traversable_edges := connector_mask | navigation_only_mask
	var cache_key := [ground_hex_mesh.mesh.get_rid(), mesh_to_tile, asset_uphill_edge, traversable_edges]
	var markers: ArrayMesh = _terrain_marking_meshes.get(cache_key)
	if markers == null:
		markers = _build_terrain_markings(mesh_to_tile, traversable_edges)
		_terrain_marking_meshes[cache_key] = markers
	_terrain_markings = MeshInstance3D.new()
	_terrain_markings.name = "TerrainMarkings"
	_terrain_markings.mesh = markers
	_terrain_markings.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_terrain_markings.visible = is_explored
	add_child(_terrain_markings)

func _build_terrain_markings(mesh_to_tile: Transform3D, traversable_edges: int) -> ArrayMesh:
	var terrain_mesh := ground_hex_mesh.mesh
	var faces := terrain_mesh.get_faces()
	for i in faces.size():
		faces[i] = mesh_to_tile * faces[i]
	var bounds := mesh_to_tile * terrain_mesh.get_aabb()
	var downhill := EDGE_DIRECTIONS[get_downhill_edge()]
	var outward := Vector2(downhill.x, downhill.z)
	var arrow := PackedVector2Array([
		Vector2(0.64, 0.0), Vector2(0.12, 0.30), Vector2(0.12, 0.12),
		Vector2(-0.35, 0.12), Vector2(-0.35, -0.12), Vector2(0.12, -0.12),
		Vector2(0.12, -0.30),
	])

	var surface := SurfaceTool.new()
	surface.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_marking(surface, arrow, outward, 1.13, 0.018, DOWNHILL_ARROW_OUTLINE_COLOR, faces, bounds)
	_add_marking(surface, arrow, outward, 0.95, 0.024, DOWNHILL_ARROW_FILL_COLOR, faces, bounds)

	# Only mark sides that the slope itself blocks. Neighbouring tiles still
	# determine whether a connector leads to a valid crossing.
	var edge_strip := PackedVector2Array([
		Vector2(0.92, -0.40), Vector2(0.92, 0.40),
		Vector2(0.87, 0.40), Vector2(0.87, -0.40),
	])
	for edge in EDGE_DIRECTIONS.size():
		if (traversable_edges & (1 << edge)) != 0:
			continue
		var direction := EDGE_DIRECTIONS[edge]
		_add_marking(surface, edge_strip, Vector2(direction.x, direction.z), 1.0, 0.02, BLOCKED_EDGE_COLOR, faces, bounds)

	var material := StandardMaterial3D.new()
	material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	material.cull_mode = BaseMaterial3D.CULL_DISABLED
	material.vertex_color_use_as_albedo = true
	surface.set_material(material)
	return surface.commit()

func _add_marking(
	surface: SurfaceTool, shape: PackedVector2Array, outward: Vector2, marking_scale: float,
	lift: float, color: Color, faces: PackedVector3Array, bounds: AABB
) -> void:
	var tangent := Vector2(-outward.y, outward.x)
	var outline := PackedVector2Array()
	for point: Vector2 in shape:
		outline.append((outward * point.x + tangent * point.y) * marking_scale)

	# Clip to the imported triangles so the markings follow each side of a crease.
	for i in range(0, faces.size(), 3):
		var a := Vector2(faces[i].x, faces[i].z)
		var ab := Vector2(faces[i + 1].x, faces[i + 1].z) - a
		var ac := Vector2(faces[i + 2].x, faces[i + 2].z) - a
		var area := ab.cross(ac)
		if is_zero_approx(area):
			continue
		var plane_gradient := Vector2(faces[i + 1].y - faces[i].y, faces[i + 2].y - faces[i].y)
		var triangle := PackedVector2Array([a, a + ab, a + ac])
		for clipped: PackedVector2Array in Geometry2D.intersect_polygons(outline, triangle):
			var center := Vector2.ZERO
			for point: Vector2 in clipped:
				center += point
			center /= float(clipped.size())
			var center_offset := center - a
			var center_y := faces[i].y + plane_gradient.dot(Vector2(center_offset.cross(ac), ab.cross(center_offset))) / area
			if center_y < _get_mesh_height(center, faces, bounds) - 0.005:
				continue
			for index in Geometry2D.triangulate_polygon(clipped):
				var point := clipped[index]
				var offset := point - a
				var height := faces[i].y + plane_gradient.dot(Vector2(offset.cross(ac), ab.cross(offset))) / area
				surface.set_color(color)
				surface.add_vertex(Vector3(point.x, height + lift, point.y))

func _get_mesh_height(point: Vector2, faces: PackedVector3Array, bounds: AABB) -> float:
	var start := Vector3(point.x, bounds.end.y + 1.0, point.y)
	var stop := Vector3(point.x, bounds.position.y - 1.0, point.y)
	var height := -INF
	for i in range(0, faces.size(), 3):
		var hit: Variant = Geometry3D.segment_intersects_triangle(start, stop, faces[i], faces[i + 1], faces[i + 2])
		if hit != null:
			height = maxf(height, (hit as Vector3).y)
	if is_finite(height):
		return height
	return get_surface_height_at(to_global(Vector3(point.x, 0.0, point.y))) - global_position.y

func _add_surface_collision() -> void:
	if ground_hex_mesh == null or ground_hex_mesh.mesh == null:
		return

	var mesh_rid := ground_hex_mesh.mesh.get_rid()
	var surface_shape := _surface_collision_shape_cache.get(mesh_rid) as Shape3D
	if surface_shape == null:
		surface_shape = ground_hex_mesh.mesh.create_trimesh_shape()
		_surface_collision_shape_cache[mesh_rid] = surface_shape

	var body := StaticBody3D.new()
	body.name = "SlopeSurface"
	body.collision_layer = SURFACE_COLLISION_LAYER
	body.collision_mask = 0
	body.set_meta("slope_surface", true)

	var collision_shape := CollisionShape3D.new()
	collision_shape.shape = surface_shape
	body.add_child(collision_shape)
	ground_hex_mesh.add_child(body)
	static_body = body
