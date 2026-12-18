package sim

// ------------------------------------------------------------------------------------------------
// Upgrade_Id identifies the one-time seasonal farm upgrades you can buy.
Upgrade_Id :: enum {
	Hand_Basket,
	Watering_Can,
	Rich_Compost,
	Solar_Irrigation,
}

// ------------------------------------------------------------------------------------------------
// Upgrade_Def holds static display text and Fruit cost for one upgrade.
Upgrade_Def :: struct {
	name: string, // Title shown in the UI.
	desc: string, // Text summary of the effect.
	cost: f64, // Cost in fruit to buy this upgrade.
}

// ------------------------------------------------------------------------------------------------
// UPGRADE_DEFS maps every Upgrade_Id to its static definition in read only memory.
@(rodata)
UPGRADE_DEFS := [Upgrade_Id]Upgrade_Def {
	.Hand_Basket = {
		name = "Hand Basket",
		desc = "2x Fruit per click",
		cost = 25.0,
	},
	.Watering_Can = {
		name = "Watering Can",
		desc = "2x Berry Bush & Apple Tree output",
		cost = 250.0,
	},
	.Rich_Compost = {name = "Rich Compost", desc = "2x all farm output", cost = 2_500.0},
	.Solar_Irrigation = {
		name = "Solar Irrigation",
		desc = "2x all farm output & +5% Fruit/s per click",
		cost = 25_000.0,
	},
}
