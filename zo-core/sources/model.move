
module zo_core::model {
    use zo_core::admin::AdminCap;
    use zo_core::rate::{Self, Rate};
    use zo_core::srate::{Self, SRate};
    use zo_core::decimal::{Self, Decimal};
    use zo_core::sdecimal::{Self, SDecimal};

    /// `RebaseFeeModel` is a struct that contains the fee base and multiplier.
    /// It's used to adjust the fee rate when the system parameter deviates from the target.
    public struct RebaseFeeModel has key {
        id: UID,
        base: Rate,
        multiplier: Decimal,
    }

    /// `ReservingFeeModel` is a struct that contains the fee multiplier.
    /// It's used to adjust the fee rate when the fund utilization is high.
    public struct ReservingFeeModel has key {
        id: UID,
        multiplier: Decimal,
    }

    /// `FundingFeeModel` is a struct that contains the fee multiplier and max rate.
    /// It's used to handle the funding fee between trading parties.
    public struct FundingFeeModel has key {
        id: UID,
        multiplier: Decimal,
        max: Rate,
    }

    // Error codes
    const ERR_INVALID_BASE: u64 = 19001;
    const ERR_INVALID_MULTIPLIER: u64 = 19002;
    const ERR_INVALID_MAX_RATE: u64 = 19003;

    const WAD: u256 = 1_000_000_000_000_000_000;

    // Constants
    const SECONDS_PER_EIGHT_HOUR: u64 = 28800; // 8 * 60 * 60

    const MAX_MODEL_FEE_RATE: u256 = WAD / 100; // 1%
    const MIN_MODEL_FEE_RATE: u256 = WAD / 10000; // 0.01%

    const MAX_MULTIPLIER_RATE: u256 = WAD / 10; // 10%
    const MIN_MULTIPLIER_RATE: u256 = WAD / 10000; // 0.01%

    const MAX_MODEL_BASE_RATE: u256 = WAD / 10; // 10%
    const MIN_MODEL_BASE_RATE: u256 = WAD / 10000; // 0.01%

    fun validate_base(base: u256) {
        assert!(base >= MIN_MODEL_BASE_RATE && base <= MAX_MODEL_BASE_RATE, ERR_INVALID_BASE);
    }

    fun validate_multiplier(multiplier: u256) {
        assert!(multiplier >= MIN_MULTIPLIER_RATE && multiplier <= MAX_MULTIPLIER_RATE, ERR_INVALID_MULTIPLIER);
    }

    fun validate_max_rate(max: u256) {
        assert!(max >= MIN_MODEL_FEE_RATE && max <= MAX_MODEL_FEE_RATE, ERR_INVALID_MAX_RATE);
    }

    /// Create a new `RebaseFeeModel` object.
    public(package) fun create_rebase_fee_model(
        base: Rate,
        multiplier: Decimal,
        ctx: &mut TxContext,
    ): ID {
        validate_base(rate::to_raw(base) as u256);
        validate_multiplier(decimal::to_raw(multiplier));

        let id = object::new(ctx);
        let model_id = object::uid_to_inner(&id);
        transfer::share_object(RebaseFeeModel { id, base, multiplier });
        model_id
    }

    /// Create a new `ReservingFeeModel` object.
    public(package) fun create_reserving_fee_model(
        multiplier: Decimal,
        ctx: &mut TxContext,
    ): ID {
        validate_multiplier(multiplier.to_raw());

        let id = object::new(ctx);
        let model_id = object::uid_to_inner(&id);
        transfer::share_object(ReservingFeeModel { id, multiplier });
        model_id
    }

    /// Create a new `FundingFeeModel` object.
    public(package) fun create_funding_fee_model(
        multiplier: Decimal,
        max: Rate,
        ctx: &mut TxContext,
    ): ID {
        validate_multiplier(multiplier.to_raw());

        let id = object::new(ctx);
        let model_id = object::uid_to_inner(&id);
        transfer::share_object(FundingFeeModel { id, multiplier, max });
        model_id
    }

    /// Compute the fee rate for the `RebaseFeeModel`.
    public fun compute_rebase_fee_rate(
        model: &RebaseFeeModel,
        increase: bool,
        ratio: Rate,
        target_ratio: Rate,
    ): Rate {
        if ((increase && rate::le(&ratio, &target_ratio))
            || (!increase && rate::ge(&ratio, &target_ratio))) {
            model.base
        } else {
            let delta_rate = decimal::mul_with_rate(
                model.multiplier,
                rate::diff(ratio, target_ratio),
            );
            rate::add(model.base, decimal::to_rate(delta_rate))
        }
    }

    /// Compute the fee rate for the `ReservingFeeModel`.
    public fun compute_reserving_fee_rate(
        model: &ReservingFeeModel,
        utilization: Rate, // fund utilization
        elapsed: u64, // time elapsed, based on 8 hours
    ): Rate {
        let daily_rate = decimal::to_rate(
            decimal::mul_with_rate(model.multiplier, utilization)
        );
        rate::div_by_u64(
            rate::mul_with_u64(daily_rate, elapsed),
            SECONDS_PER_EIGHT_HOUR,
        )
    }

    /// Compute the fee rate for the `FundingFeeModel`.
    public fun compute_funding_fee_rate(
        model: &FundingFeeModel,
        pnl_per_lp: SDecimal, // pnl per lp token
        elapsed: u64, // time elapsed, based on 8 hours
    ): SRate {
        let mut daily_rate = decimal::to_rate(
            decimal::mul(model.multiplier, sdecimal::value(&pnl_per_lp))
        );
        if (rate::gt(&daily_rate, &model.max)) {
            daily_rate = model.max;
        };
        let seconds_rate = rate::div_by_u64(
            rate::mul_with_u64(daily_rate, elapsed),
            SECONDS_PER_EIGHT_HOUR,
        );
        srate::from_rate(
            !sdecimal::is_positive(&pnl_per_lp),
            seconds_rate,
        )
    }

    /// Update the `RebaseFeeModel`.
    entry fun update_rebase_fee_model(
        _a: &AdminCap,
        model: &mut RebaseFeeModel,
        base: u128,
        multiplier: u256,
        _ctx: &mut TxContext,
    ) {
        validate_base(base as u256);
        validate_multiplier(multiplier);

        model.base = rate::from_raw(base);
        model.multiplier = decimal::from_raw(multiplier);
    }

    /// Update the `ReservingFeeModel`.
    entry fun update_reserving_fee_model(
        _a: &AdminCap,
        model: &mut ReservingFeeModel,
        multiplier: u256,
        _ctx: &mut TxContext,
    ) {
        validate_multiplier(multiplier);

        model.multiplier = decimal::from_raw(multiplier);
    }

    /// Update the `FundingFeeModel`.
    entry fun update_funding_fee_model(
        _a: &AdminCap,
        model: &mut FundingFeeModel,
        multiplier: u256,
        max: u128,
        _ctx: &mut TxContext,
    ) {
        validate_multiplier(multiplier);
        validate_max_rate(max as u256);

        model.multiplier = decimal::from_raw(multiplier);
        model.max = rate::from_raw(max);
    }
}