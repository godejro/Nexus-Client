-- LuaFormatter off
-- Shop offer types
SHOP_OFFER_TYPE_ITEM             = 0
SHOP_OFFER_TYPE_MOUNT            = 1
SHOP_OFFER_TYPE_OUTFIT           = 2
SHOP_OFFER_TYPE_ITEM_DOUBLE      = 3
SHOP_OFFER_TYPE_BONUS_PROMOTION  = 4
SHOP_OFFER_TYPE_WEEKLY_EXPANSION = 5
-- 15.40: 5 is the elite promotion point (paid with Elite Bounty Points)
SHOP_OFFER_TYPE_ELITE_PROMOTION  = 5
SHOP_OFFER_TYPE_WEEKLY_TALISMAN  = 6
SHOP_OFFER_TYPE_REROLL_LIMIT     = 7
SHOP_RESOURCE_ELITE_BOUNTY       = 90

SHOP_BACKDROP_IMAGES = {
    [SHOP_OFFER_TYPE_OUTFIT]          = '/game_taskboard/assets/images/backdrop_huntingtaskpoint_shop_outfit',
    [SHOP_OFFER_TYPE_MOUNT]           = '/game_taskboard/assets/images/backdrop_huntingtaskpoint_shop_Mount',
    [SHOP_OFFER_TYPE_ITEM]            = '/game_taskboard/assets/images/backdrop_huntingtaskpoint_shop_decoration',
    [SHOP_OFFER_TYPE_ITEM_DOUBLE]     = '/game_taskboard/assets/images/backdrop_huntingtaskpoint_shop_decoration',
    [SHOP_OFFER_TYPE_BONUS_PROMOTION] = '/game_taskboard/assets/images/backdrop_huntingtaskpoint_shop_boost',
}

-- Display texts for offer types that are not provided by the server (bonus promotion).
SHOP_BONUS_DEFAULTS = {
    [SHOP_OFFER_TYPE_BONUS_PROMOTION] = {
        title       = "Bonus Promotion Point",
        description = "Earn up to 50 Promotion Points to spend in your Wheel of Destiny.\nAlready purchased %d / 50.",
        image       = '/game_taskboard/assets/images/icon_tasksystem_promotionpoint'
    },
    [SHOP_OFFER_TYPE_ELITE_PROMOTION] = {
        title       = "Bonus Promotion Point (Elite Tasks)",
        description = "Earn up to 50 Promotion Points to spend in your Wheel of Destiny.\nAlready purchased %d / 50.\nPaid with Elite Bounty Points.",
        image       = '/game_taskboard/assets/images/icon_tasksystem_promotionpoint',
        resource    = SHOP_RESOURCE_ELITE_BOUNTY
    },
    [SHOP_OFFER_TYPE_WEEKLY_TALISMAN] = {
        title       = "Bounty Talisman Weekly Upgrade",
        description = "Your Bounty Talisman bonuses also apply to creatures of your Weekly Tasks. This does not apply to \"Any Creature\" tasks.",
        image       = '/game_taskboard/assets/images/icon-bountytasks'
    },
    [SHOP_OFFER_TYPE_REROLL_LIMIT] = {
        title       = "Increased Reroll Token Limit",
        description = "Increases the number of Reroll Tokens you can store from 10 to 20.",
        image       = '/game_taskboard/assets/images/icon-currency-taskreroll'
    }
}

-- Purchase result codes from server
SHOP_ERR_NOT_FOUND    = 1
SHOP_ERR_ALREADY_BOUGHT = 2
SHOP_ERR_NO_POINTS    = 3
SHOP_ERR_NEED_BASE    = 4
SHOP_ERR_STORE_INBOX  = 5
-- LuaFormatter on
