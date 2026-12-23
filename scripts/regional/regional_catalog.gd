class_name RegionalCatalog
extends Resource

@export var discoveries: Array[DiscoveryDefinition] = []
@export var projects: Array[CommunityProjectDefinition] = []
@export var incidents: Array[IncidentDefinition] = []
@export var commissions: Array[SiteCommissionSet] = []

@export_group("Incident timing")
## Begin counting down once a village project is complete and this many commissions have returned.
@export_range(0, 100, 1) var minimum_incident_commissions := 3
@export_range(30.0, 1800.0, 10.0) var incident_interval := 180.0
## Delay before looking again if no eligible sites are available.
@export_range(1.0, 300.0, 1.0) var incident_retry_seconds := 30.0

@export_group("Mine safety")
@export_range(0.0, 1.0, 0.05) var supported_collapse_multiplier := 0.25
@export_range(0.0, 1.0, 0.01) var temporary_support_risk := 0.08
