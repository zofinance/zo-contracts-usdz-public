module zo_core::usdz {
    use sui::coin;
    use sui::url;
    use sui::transfer;
    use sui::tx_context::{Self, TxContext};
    use std::option;

    use zo_core::rate;
    use zo_core::market::create_market;
    use zo_core::admin::create_admin_cap;

    public struct USDZ has drop {}

    // This init function will run during deployment
    fun init(witness: USDZ, ctx: &mut TxContext) {
        create_admin_cap(ctx);

        let (treasury, metadata) = coin::create_currency(
            witness,
            6,
            b"USDZ",
            b"USDZ",
            b"Yield-bearing stable LP Token for ZO Perpetuals Market",
            option::some(
                url::new_unsafe_from_bytes(
                    b"http://img.zofinance.io/usdz.png"
                )
            ),
            ctx,
        );
        transfer::public_freeze_object(metadata);

        create_market(
            coin::treasury_into_supply(treasury),
            rate::from_percent(5),
            ctx,
        );
    }
}
