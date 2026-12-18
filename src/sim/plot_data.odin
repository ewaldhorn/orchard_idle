package sim

// ------------------------------------------------------------------------------------------------
// Plot constants
PLOT_COST_GROWTH :: 1.15 // Plot costs grow exponentially by PLOT_COST_GROWTH per owned plot.

// ------------------------------------------------------------------------------------------------
// Plot_Id identifies each automated farm plot.
// To keep things easier to sync, the enum order defines the display order as well as the save file
// array layout.
Plot_Id :: enum {
	Berry_Bush,
	Apple_Tree,
	Citrus_Grove,
	Greenhouse,
	Fruit_Orchard,
}

// ------------------------------------------------------------------------------------------------
// Plot_Def holds the name and base properties for a plot.
Plot_Def :: struct {
	name:      string, // Text label shown in the UI.
	base_cost: f64, // Starting cost in fruit.
	base_rate: f64, // Base output in fruit per second.
}

// ------------------------------------------------------------------------------------------------
// PLOT_DEFS maps every Plot_Id to balance numbers in read only memory.
@(rodata)
PLOT_DEFS := [Plot_Id]Plot_Def {
	.Berry_Bush = {name = "Berry Bush", base_cost = 10.0, base_rate = 0.5},
	.Apple_Tree = {name = "Apple Tree", base_cost = 100.0, base_rate = 4.0},
	.Citrus_Grove = {name = "Citrus Grove", base_cost = 1_000.0, base_rate = 25.0},
	.Greenhouse = {name = "Greenhouse", base_cost = 12_000.0, base_rate = 160.0},
	.Fruit_Orchard = {name = "Fruit Orchard", base_cost = 150_000.0, base_rate = 1_000.0},
}
