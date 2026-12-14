extends RefCounted
const D = preload("res://Objects/Navigation/PollingDispatcher.gd")
var rows: Array[PackedStringArray] = []
var log_file: FileAccess
var prefix: String
var core: D
var waits: Array[int] = []
var crossings: Array[int] = []
var registered := 0
var batches := 0
var primary := 0
var extras := 0
var reservations := 0
var cpu := 0
var last_progress := 0
var max_gap := 0
var hz := Engine.physics_ticks_per_second
var stalls := 0
const STALL_SECONDS := 5

func _init(engine: D, path: String) -> void:
	core = engine
	prefix = path
	if prefix != "":
		log_file = FileAccess.open(prefix + "_events.csv", FileAccess.WRITE)
		if log_file:
			log_file.store_csv_line(["tick","event","token","agent","source","target","step","edge","sign","main"])
		else:
			push_error("Cannot write events to " + prefix)
	core.event.connect(_event)
	core.batch.connect(_batch)

func _batch(n: int, m: int) -> void:
	batches += 1
	primary += n
	extras += m

func _event(kind: String, r: D.Request, step: int) -> void:
	match kind:
		"register":
			registered += 1
		"cancel":
			registered -= 1
		"admit":
			waits.append(r.admitted - r.registered)
		"exit":
			crossings.append(r.exited - r.entered)
	if kind in ["entry", "clear", "exit"]:
		last_progress = core.tick
	if log_file:
		var link: Vector2i = r.path[step] if step >= 0 else Vector2i(-1,0)
		rows.append(PackedStringArray([core.tick,kind,r.token,r.agent,r.source,r.target,step,link.x,link.y,core.main if kind == "plan" else core.last]))

func sample(cost: int) -> void:
	for row in rows:
		log_file.store_csv_line(row)
	rows.clear()
	cpu += cost
	for value in core.current.counts:
		reservations += absi(value)
	if core.active.is_empty():
		last_progress = core.tick
	var gap := core.tick - last_progress
	max_gap = maxi(max_gap, gap)
	if gap == STALL_SECONDS * hz:
		stalls += 1

func _mean(data: Array[int]) -> float:
	return float(data.reduce(func(a,b): return a+b, 0)) / (maxi(1,data.size()) * hz)

func _percentile(p: float) -> float:
	return float(waits[ceili(p * waits.size()) - 1]) / hz if waits else 0.0

func save(k: int, agents: int, seed_value: int, speed: float, yielding: bool, traffic: String) -> void:
	if not log_file or core.tick == 0:
		return
	log_file.flush()
	var file := FileAccess.open(prefix + "_summary.csv", FileAccess.WRITE)
	if not file:
		push_error("Cannot write summary to " + prefix)
		return
	waits.sort()
	var seconds := float(core.tick) / hz
	var limits := PackedInt32Array()
	for gate in core.queues.size():
		limits.append(core.limit_for(gate, k))
	file.store_csv_line(["mode","junction_yield","agents","seed","speed","k_final","seconds","registered","admitted","exits","exits_s","wait_mean_s","wait_p50_s","wait_p95_s","wait_max_s","inside_mean_s","unfinished_fraction","batch_mean","extras_mean","reservations_mean","max_gap_s","gaps_5s","dispatch_us_tick","errors","traffic","hz","k_per_gate_final","service_order","k_max_b_final"])
	file.store_csv_line(PackedStringArray(["B" if core.extended else "A",yielding,agents,seed_value,speed,k,seconds,registered,waits.size(),crossings.size(),crossings.size()/seconds,
		_mean(waits),_percentile(0.5),_percentile(0.95),_percentile(1.0),_mean(crossings),float(registered-crossings.size())/maxi(1,registered),
		float(primary+extras)/maxi(1,batches),float(extras)/maxi(1,batches),float(reservations)/core.tick,float(max_gap)/hz,stalls,float(cpu)/core.tick,core.errors,traffic,hz,str(limits),str(core.service_order()),core.k_max_b if core.extended else ""]))
	file.close()
