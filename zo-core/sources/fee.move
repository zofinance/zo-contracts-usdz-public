module zo_core::fee {
    use zo_core::rate::{Self, Rate};

    // === Errors ===
    const ERR_INVALID_FEE_RATE: u64 = 1001;
    const ERR_INVALID_FEE_COLLECTOR: u64 = 1002;

    // `FeeConfig` is a struct that contains the fee rate.
    public struct FeeConfig has key, store {
        // The ID of the fee config.
        id: UID,
        // `fee_rate` is designed to be unique for each fee holder,
        // which supports modifying in future.
        fee_rate: Rate,

        // `fee_collector` is the address that collects the fee.
        fee_collector: address,
    }

    // Create a new `FeeConfig`.
    public(package) fun new_fee_config(
        fee_rate: Rate,
        fee_collector: address,
        ctx: &mut TxContext,
    ): FeeConfig {
        let one = rate::one();
        let zero = rate::zero();
        assert!(rate::lt(&fee_rate, &one), ERR_INVALID_FEE_RATE);
        assert!(rate::gt(&fee_rate, &zero), ERR_INVALID_FEE_RATE);
        assert!(fee_collector != @0x0, ERR_INVALID_FEE_COLLECTOR);
        FeeConfig {
            id: object::new(ctx),
            fee_rate,
            fee_collector,
        }
    }

    // Delete a `FeeConfig`.
    public(package) fun set_fee_config_rate(
        fee_config: &mut FeeConfig,
        fee_rate: Rate,
        fee_collector: address,
    ) {
        fee_config.fee_rate = fee_rate;
        fee_config.fee_collector = fee_collector;
    }

    // Get the fee rate.
    public fun get_fee_rate(fee_config: &FeeConfig): Rate {
        fee_config.fee_rate
    }

    // Get the fee collector.
    public fun get_fee_collector(fee_config: &FeeConfig): address {
        fee_config.fee_collector
    }
}
