module zo_core::scard {
    use zo_core::rate::{Self, Rate};
    use sudo_nft::card::{Self, SudoCard};
    use zo_core::decimal::{ Self };
    use std::u64::{ Self };

    // sudo card constants
    const BLACK_CARD_TIER: u8 = 0;
    const EMERALD_CARD_TIER: u8 = 1;
    const SILVER_CARD_TIER: u8 = 2;

    const BLACK_CARD_MAX_REBATE: u64 = 50;
    const EMERALD_CARD_MAX_REBATE: u64 = 45;
    const SILVER_CARD_MAX_REBATE: u64 = 35;
    const BLACK_CARD_START_REBATE: u64 = 20;
    const EMERALD_CARD_START_REBATE: u64 = 15;
    const SILVER_CARD_START_REBATE: u64 = 12;

    public(package) fun calculate_card_rebate_rate(scard: &SudoCard): Rate {
        let max_rebate = max_rebate_for_tier(card::get_tier(scard));
        if (max_rebate == 0) {
            return rate::zero()
        };
        let start_rebate = start_rebate_for_tier(card::get_tier(scard));

        let level = (card::get_level(scard) as u64);
        let cap_level: u64 = 25; // The level at which the fee rebate rate caps
        let level_squared = u64::min(level * level, cap_level * cap_level);

        // Calculate the rebate rate (in decimals, assuming max_rebate is in percentage)
        // (start_rebate + (max_rebate - start_rebate) * level_squared / cap_level_squared) / 100
        let rebate_rate = decimal::div_by_u64(
            decimal::add(
                decimal::from_u64(start_rebate),
                decimal::div_by_u64(
                    decimal::from_u64(
                        (max_rebate - start_rebate) * level_squared
                    ),
                    (cap_level * cap_level)
                )
            ),
            100
        );

        decimal::to_rate(rebate_rate)
    }

    public(package) fun start_rebate_for_tier(tier: u8,): u64 {
        if (tier == BLACK_CARD_TIER) { BLACK_CARD_START_REBATE }
        else if (tier == EMERALD_CARD_TIER) { EMERALD_CARD_START_REBATE }
        else if (tier == SILVER_CARD_TIER) { SILVER_CARD_START_REBATE }
        else {(0 as u64) }
    }

    public(package) fun max_rebate_for_tier(tier: u8,): u64 {
        if (tier == BLACK_CARD_TIER) { BLACK_CARD_MAX_REBATE }
        else if (tier == EMERALD_CARD_TIER) { EMERALD_CARD_MAX_REBATE }
        else if (tier == SILVER_CARD_TIER) { SILVER_CARD_MAX_REBATE }
        else {(0 as u64) }
    }
}
