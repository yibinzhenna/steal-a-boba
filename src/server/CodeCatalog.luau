--!strict

local rewards: { [string]: number? } = {
	welcome = 2400,
	boba = 4500,
	sweetstart = 6000,
}

return table.freeze(rewards)
