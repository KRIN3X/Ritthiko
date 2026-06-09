extends Node
class_name MapConnections

# Canonical adjacency list for your current map (Risiko / Risk classic).
# Keys MUST match the CenterPoint node names under `Countries_centerPoints`.
const ADJ: Dictionary = {
	# --- North America ---
	"Alaska": ["Kamchatka", "Territorio Del NordOvest", "Alberta"],
	"Territorio Del NordOvest": ["Alaska", "Alberta", "Ontario", "Groenlandia"],
	"Alberta": ["Alaska", "Territorio Del NordOvest", "Ontario", "Stati Uniti Occidentali"],
	"Ontario": ["Territorio Del NordOvest", "Alberta", "Stati Uniti Occidentali", "Stati Uniti Orientali", "Quebec", "Groenlandia"],
	"Quebec": ["Ontario", "Stati Uniti Orientali", "Groenlandia"],
	"Groenlandia": ["Territorio Del NordOvest", "Ontario", "Quebec", "Islanda"],
	"Stati Uniti Occidentali": ["Alberta", "Ontario", "Stati Uniti Orientali", "America Centrale"],
	"Stati Uniti Orientali": ["Stati Uniti Occidentali", "Ontario", "Quebec", "America Centrale"],
	"America Centrale": ["Stati Uniti Occidentali", "Stati Uniti Orientali", "Venezuela"],

	# --- South America ---
	"Venezuela": ["America Centrale", "Peru", "Brasile"],
	"Peru": ["Venezuela", "Brasile", "Argentina"],
	"Brasile": ["Venezuela", "Peru", "Argentina", "Africa Del Nord"],
	"Argentina": ["Peru", "Brasile"],

	# --- Europe ---
	"Islanda": ["Groenlandia", "Gran Bretagna", "Scandinavia"],
	"Gran Bretagna": ["Islanda", "Scandinavia", "Europa Settentrionale", "Europa Occidentale"],
	"Scandinavia": ["Islanda", "Gran Bretagna", "Europa Settentrionale", "Ucraina"],
	"Europa Occidentale": ["Gran Bretagna", "Europa Settentrionale", "Europa Meridionale", "Africa Del Nord"],
	"Europa Settentrionale": ["Gran Bretagna", "Scandinavia", "Ucraina", "Europa Meridionale", "Europa Occidentale"],
	"Europa Meridionale": ["Europa Occidentale", "Europa Settentrionale", "Ucraina", "Egitto", "Africa Del Nord", "Medio Oriente"],
	"Ucraina": ["Scandinavia", "Europa Settentrionale", "Europa Meridionale", "Urali", "Afghanistan", "Medio Oriente"],

	# --- Africa ---
	"Africa Del Nord": ["Brasile", "Europa Occidentale", "Europa Meridionale", "Egitto", "Africa Orientale", "Congo"],
	"Egitto": ["Europa Meridionale", "Medio Oriente", "Africa Orientale", "Africa Del Nord"],
	"Africa Orientale": ["Egitto", "Africa Del Nord", "Congo", "Africa Del Sud", "Madagascar"],
	"Congo": ["Africa Del Nord", "Africa Orientale", "Africa Del Sud"],
	"Africa Del Sud": ["Congo", "Africa Orientale", "Madagascar"],
	"Madagascar": ["Africa Del Sud", "Africa Orientale"],

	# --- Asia ---
	"Urali": ["Ucraina", "Siberia", "Cina", "Afghanistan"],
	"Siberia": ["Urali", "Jacuzia", "Cita", "Mongolia", "Cina"],
	"Jacuzia": ["Siberia", "Cita", "Kamchatka"],
	# In your scene you use "Cita" (Chita) as the Irkutsk-area.
	"Cita": ["Siberia", "Jacuzia", "Kamchatka", "Mongolia"],
	"Kamchatka": ["Jacuzia", "Cita", "Mongolia", "Giappone", "Alaska"],
	"Mongolia": ["Siberia", "Cita", "Kamchatka", "Giappone", "Cina"],
	"Giappone": ["Kamchatka", "Mongolia"],
	# NOTE: In this project’s map variant, Afghanistan is NOT connected to India.
	"Afghanistan": ["Ucraina", "Urali", "Cina", "Medio Oriente"],
	"Medio Oriente": ["Europa Meridionale", "Egitto", "Afghanistan", "India", "Ucraina","Cina"],
	"India": ["Medio Oriente", "Cina", "Siam"],
	"Cina": ["Urali", "Siberia", "Mongolia", "Siam", "India", "Afghanistan", "Medio Oriente"],
	"Siam": ["India", "Cina", "Indonesia"],

	# --- Oceania ---
	"Indonesia": ["Siam", "Nuova Guinea", "Australia Occidentale"],
	"Nuova Guinea": ["Indonesia", "Australia Occidentale", "Australia Orientale"],
	"Australia Occidentale": ["Indonesia", "Nuova Guinea", "Australia Orientale"],
	"Australia Orientale": ["Australia Occidentale", "Nuova Guinea"],
}

static func apply(center_points: Dictionary) -> void:
	# Fill each CenterPoint.ConnectedPoints (NodePath list) based on ADJ.
	# Uses sibling paths (../NeighborName) because all CPs are under Countries_centerPoints.
	if center_points == null:
		return

	# Clear first (important when reloading / reinstate).
	for name in center_points.keys():
		var cp: CenterPoint = center_points[name] as CenterPoint
		if cp != null:
			cp.ConnectedPoints = []

	for name in ADJ.keys():
		if not center_points.has(name):
			push_warning("[MapConnections] Missing CenterPoint node: %s" % str(name))
			continue
		var cp: CenterPoint = center_points[name] as CenterPoint
		var paths: Array[NodePath] = []
		for nb_name in ADJ[name]:
			if not center_points.has(nb_name):
				push_warning("[MapConnections] Missing neighbor CenterPoint node: %s -> %s" % [str(name), str(nb_name)])
				continue
			paths.append(NodePath("../%s" % str(nb_name)))
		cp.ConnectedPoints = paths

	# Optional sanity: ensure symmetry (A<->B).
	for name in ADJ.keys():
		for nb in ADJ[name]:
			if ADJ.has(nb) and not ADJ[nb].has(name):
				push_warning("[MapConnections] Asymmetry: %s lists %s but not vice versa" % [str(name), str(nb)])
