module zo_core::pool {
    use std::type_name::{Self, TypeName};

    use sui::vec_set::{Self, VecSet};
    use sui::balance::{Self, Balance};

    use zo_core::admin::AdminCap;
    use zo_core::rate::{Self, Rate};
    use zo_core::srate::{Self, SRate};
    use zo_core::decimal::{Self, Decimal};
    use zo_core::sdecimal::{Self, SDecimal};
    use zo_core::model::{
        Self, RebaseFeeModel, ReservingFeeModel, FundingFeeModel,
    };
    use zo_core::fee::{Self, FeeConfig};
    use zo_core::agg_price::{Self, AggPrice, AggPriceConfig};
    use zo_core::position::{Self, Position, PositionConfig, PositionInstantExitFeeConfig};

    // === Storage ===

    public struct Vault<phantom C> has store {
        enabled: bool,
        weight: Decimal,
        reserving_fee_model: ID,
        price_config: AggPriceConfig,

        last_update: u64,
        liquidity: Balance<C>,
        reserved_amount: u64,
        unrealised_reserving_fee_amount: Decimal,
        acc_reserving_rate: Rate,
    }

    public struct Symbol has store {
        open_enabled: bool,
        decrease_enabled: bool,
        liquidate_enabled: bool,
        supported_collaterals: VecSet<TypeName>,
        funding_fee_model: ID,
        price_config: AggPriceConfig,

        last_update: u64,
        opening_amount: u64,
        opening_size: Decimal,
        realised_pnl: SDecimal,
        unrealised_funding_fee_value: SDecimal,
        acc_funding_rate: SRate,
    }

    // === Cache State ===

    public struct OpenPositionResult<phantom C> {
        position: Position<C>,
        referral_rebate: Balance<C>,
        fee_rebate: Balance<C>,
        scard_rebate: Option<Balance<C>>,
        event: OpenPositionSuccessEvent,
    }

    public struct DecreasePositionResult<phantom C> {
        to_trader: Balance<C>,
        referral_rebate: Balance<C>,
        fee_rebate: Balance<C>,
        scard_rebate: Option<Balance<C>>,
        event: DecreasePositionSuccessEvent,
    }

    public struct DecreasePositionResultV1<phantom C> {
        to_trader: Balance<C>,
        referral_rebate: Balance<C>,
        fee_rebate: Balance<C>,
        scard_rebate: Option<Balance<C>>,
        event: DecreasePositionSuccessEventV1,
    }
    // === Position Events ===

    public struct OpenPositionSuccessEvent has copy, drop {
        position_config: PositionConfig,
        collateral_price: Decimal,
        index_price: Decimal,
        open_amount: u64,
        open_fee_amount: u64,
        reserve_amount: u64,
        collateral_amount: u64,
        referral_rebate_amount: u64,
        fee_rebate_amount: u64,
        scard_rebate_amount: Option<u64>,
        referrer: address,
    }

    public struct DecreasePositionSuccessEvent has copy, drop {
        collateral_price: Decimal,
        index_price: Decimal,
        decrease_amount: u64,
        decrease_fee_value: Decimal,
        reserving_fee_value: Decimal,
        funding_fee_value: SDecimal,
        delta_realised_pnl: SDecimal,
        closed: bool,
        has_profit: bool,
        settled_amount: u64,
        referral_rebate_amount: u64,
        fee_rebate_amount: u64,
        scard_rebate_amount: Option<u64>,
        referrer: address,
    }

    public struct DecreasePositionSuccessEventV1 has copy, drop {
        collateral_price: Decimal,
        index_price: Decimal,
        decrease_amount: u64,
        decrease_fee_value: Decimal,
        reserving_fee_value: Decimal,
        funding_fee_value: SDecimal,
        instant_exit_fee_value: Decimal,
        instant_exit_fee_tier: u8,
        delta_realised_pnl: SDecimal,
        closed: bool,
        has_profit: bool,
        settled_amount: u64,
        referral_rebate_amount: u64,
        fee_rebate_amount: u64,
        scard_rebate_amount: Option<u64>,
        referrer: address,
    }

    public struct DecreaseReservedFromPositionEvent has copy, drop {
        decrease_amount: u64,
    }

    public struct PledgeInPositionEvent has copy, drop {
        pledge_amount: u64,
    }

    public struct RedeemFromPositionEvent has copy, drop {
        collateral_price: Decimal,
        index_price: Decimal,
        redeem_amount: u64,
    }

    public struct LiquidatePositionEvent has copy, drop {
        liquidator: address,
        collateral_price: Decimal,
        index_price: Decimal,
        position_size: Decimal,
        reserving_fee_value: Decimal,
        funding_fee_value: SDecimal,
        delta_realised_pnl: SDecimal,
        loss_amount: u64,
        liquidator_bonus_amount: u64,
        liquidation_amount: u64,
    }

    // === Errors ===

    // vault errors
    const ERR_VAULT_DISABLED: u64 = 100;
    const ERR_INSUFFICIENT_SUPPLY: u64 = 101;
    const ERR_INSUFFICIENT_LIQUIDITY: u64 = 102;
    // symbol errors
    const ERR_COLLATERAL_NOT_SUPPORTED: u64 = 103;
    const ERR_OPEN_DISABLED: u64 = 104;
    const ERR_DECREASE_DISABLED: u64 = 105;
    const ERR_LIQUIDATE_DISABLED: u64 = 106;
    // deposit, withdraw or swap errors
    const ERR_INVALID_SWAP_AMOUNT: u64 = 107;
    const ERR_INVALID_DEPOSIT_AMOUNT: u64 = 108;
    const ERR_INVALID_BURN_AMOUNT: u64 = 109;
    const ERR_UNEXPECTED_MARKET_VALUE: u64 = 110;
    const ERR_AMOUNT_OUT_TOO_LESS: u64 = 111;
    // model errors
    const ERR_MISMATCHED_RESERVING_FEE_MODEL: u64 = 112;
    const ERR_MISMATCHED_FUNDING_FEE_MODEL: u64 = 113;

    // === Internal Functions ===

    fun refresh_vault<C>(
        vault: &mut Vault<C>,
        reserving_fee_model: &ReservingFeeModel,
        timestamp: u64,
    ) {
        let delta_rate = vault_delta_reserving_rate(
            vault,
            reserving_fee_model,
            timestamp,
        );
        vault.acc_reserving_rate = vault_acc_reserving_rate(vault, delta_rate);
        vault.unrealised_reserving_fee_amount =
            vault_unrealised_reserving_fee_amount(vault, delta_rate);
        vault.last_update = timestamp;
    }

    fun refresh_symbol(
        symbol: &mut Symbol,
        funding_fee_model: &FundingFeeModel,
        delta_size: SDecimal,
        lp_supply_amount: Decimal,
        timestamp: u64,
    ) {
        let delta_rate = symbol_delta_funding_rate(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );
        symbol.acc_funding_rate = symbol_acc_funding_rate(symbol, delta_rate);
        symbol.unrealised_funding_fee_value =
            symbol_unrealised_funding_fee_value(symbol, delta_rate);
        symbol.last_update = timestamp;
    }

    // === Public Read Functions ===

    public fun vault_enabled<C>(vault: &Vault<C>): bool {
        vault.enabled
    }

    public fun vault_weight<C>(vault: &Vault<C>): Decimal {
        vault.weight
    }

    public fun vault_reserving_fee_model<C>(vault: &Vault<C>): &ID {
        &vault.reserving_fee_model
    }

    public fun vault_price_config<C>(vault: &Vault<C>): &AggPriceConfig {
        &vault.price_config
    }

    public fun vault_liquidity_amount<C>(vault: &Vault<C>): u64 {
        balance::value(&vault.liquidity)
    }

    public fun vault_reserved_amount<C>(vault: &Vault<C>): u64 {
        vault.reserved_amount
    }

    public fun vault_utilization<C>(vault: &Vault<C>): Rate {
        let supply_amount = vault_supply_amount(vault);
        if (decimal::is_zero(&supply_amount)) {
            rate::zero()
        } else {
            decimal::to_rate(
                decimal::div(
                    decimal::from_u64(vault.reserved_amount),
                    supply_amount,
                )
            )
        }
    }

    public fun vault_supply_amount<C>(vault: &Vault<C>): Decimal {
        // liquidity_amount + reserved_amount + unrealised_reserving_fee_amount
        decimal::add(
            decimal::from_u64(
                balance::value(&vault.liquidity) + vault.reserved_amount
            ),
            vault.unrealised_reserving_fee_amount,
        )
    }

    public fun vault_delta_reserving_rate<C>(
        vault: &Vault<C>,
        reserving_fee_model: &ReservingFeeModel,
        timestamp: u64,
    ): Rate {
        if (vault.last_update > 0) {
            let elapsed = timestamp - vault.last_update;
            if (elapsed > 0) {
                return model::compute_reserving_fee_rate(
                    reserving_fee_model,
                    vault_utilization(vault),
                    elapsed,
                )
            }
        };
        rate::zero()
    }

    public fun vault_acc_reserving_rate<C>(
        vault: &Vault<C>,
        delta_rate: Rate,
    ): Rate {
        rate::add(vault.acc_reserving_rate, delta_rate)
    }

    public fun vault_unrealised_reserving_fee_amount<C>(
        vault: &Vault<C>,
        delta_rate: Rate,
    ): Decimal {
        decimal::add(
            vault.unrealised_reserving_fee_amount,
            decimal::mul_with_rate(
                decimal::from_u64(vault.reserved_amount),
                delta_rate,
            ),
        )
    }

    public fun symbol_open_enabled(symbol: &Symbol): bool {
        symbol.open_enabled
    }

    public fun symbol_decrease_enabled(symbol: &Symbol): bool {
        symbol.decrease_enabled
    }

    public fun symbol_liquidate_enabled(symbol: &Symbol): bool {
        symbol.liquidate_enabled
    }

    public fun symbol_supported_collaterals(symbol: &Symbol): &VecSet<TypeName> {
        &symbol.supported_collaterals
    }

    public fun symbol_funding_fee_model(symbol: &Symbol): &ID {
        &symbol.funding_fee_model
    }

    public fun symbol_price_config(symbol: &Symbol): &AggPriceConfig {
        &symbol.price_config
    }

    public fun symbol_opening_amount(symbol: &Symbol): u64 {
        symbol.opening_amount
    }

    public fun symbol_opening_size(symbol: &Symbol): Decimal {
        symbol.opening_size
    }

    public fun symbol_pnl_per_lp(
        symbol: &Symbol,
        delta_size: SDecimal,
        lp_supply_amount: Decimal,
    ): SDecimal {
        let pnl = sdecimal::add(
            sdecimal::add(
                symbol.realised_pnl,
                symbol.unrealised_funding_fee_value,
            ),
            delta_size,
        );
        sdecimal::div_by_decimal(pnl, lp_supply_amount)
    }

    public fun symbol_delta_funding_rate(
        symbol: &Symbol,
        funding_fee_model: &FundingFeeModel,
        delta_size: SDecimal,
        lp_supply_amount: Decimal,
        timestamp: u64,
    ): SRate {
        if (symbol.last_update > 0) {
            let elapsed = timestamp - symbol.last_update;
            if (elapsed > 0) {
                return model::compute_funding_fee_rate(
                    funding_fee_model,
                    symbol_pnl_per_lp(symbol, delta_size, lp_supply_amount),
                    elapsed,
                )
            }
        };
        srate::zero()
    }

    public fun symbol_acc_funding_rate(
        symbol: &Symbol,
        delta_rate: SRate,
    ): SRate {
        srate::add(symbol.acc_funding_rate, delta_rate)
    }

    public fun symbol_unrealised_funding_fee_value(
        symbol: &Symbol,
        delta_rate: SRate,    
    ): SDecimal {
        sdecimal::add(
            symbol.unrealised_funding_fee_value,
            sdecimal::from_decimal(
                srate::is_positive(&delta_rate),
                decimal::mul_with_rate(
                    symbol.opening_size,
                    srate::value(&delta_rate),
                ),
            ),
        )
    }

    public fun symbol_delta_size(
        symbol: &Symbol,
        price: &AggPrice,
        long: bool,
    ): SDecimal {
        let latest_size = agg_price::coins_to_value(
            price,
            symbol.opening_amount,
        );
        let cmp = decimal::gt(&latest_size, &symbol.opening_size);
        let (is_positive, value) = if (cmp) {
            (!long, decimal::sub(latest_size, symbol.opening_size))
        } else {
            (long, decimal::sub(symbol.opening_size, latest_size))
        };

        sdecimal::from_decimal(is_positive, value)
    }

    public fun compute_rebase_fee_rate(
        model: &RebaseFeeModel,
        increase: bool,
        vault_value: Decimal,
        total_vaults_value: Decimal,
        vault_weight: Decimal,
        total_vaults_weight: Decimal,
    ): Rate {
        if (decimal::eq(&vault_value, &total_vaults_value)) {
            // first deposit or withdraw all should be zero fee
            rate::zero()
        } else {
            let ratio = decimal::to_rate(
                decimal::div(vault_value, total_vaults_value)
            );
            let target_ratio = decimal::to_rate(
                decimal::div(vault_weight, total_vaults_weight)
            );

            model::compute_rebase_fee_rate(model, increase, ratio, target_ratio)
        }
    }

    // === Public Write Functions ===

    public(package) fun new_vault<C>(
        weight: u256,
        model_id: ID,
        price_config: AggPriceConfig,
    ): Vault<C> {
        Vault {
            enabled: true,
            weight: decimal::from_raw(weight),
            reserving_fee_model: model_id,
            price_config,
            last_update: 0,
            liquidity: balance::zero(),
            reserved_amount: 0,
            unrealised_reserving_fee_amount: decimal::zero(),
            acc_reserving_rate: rate::zero(),
        }
    }

    public(package) fun mut_vault_price_config<C>(vault: &mut Vault<C>): &mut AggPriceConfig {
        &mut vault.price_config
    }

    public(package) fun new_symbol(
        model_id: ID,
        price_config: AggPriceConfig,
    ): Symbol {
        Symbol {
            open_enabled: true,
            decrease_enabled: true,
            liquidate_enabled: true,
            supported_collaterals: vec_set::empty(),
            funding_fee_model: model_id,
            price_config,
            last_update: 0,
            opening_amount: 0,
            opening_size: decimal::zero(),
            realised_pnl: sdecimal::zero(),
            unrealised_funding_fee_value: sdecimal::zero(),
            acc_funding_rate: srate::zero(),
        }
    }

    public(package) fun mut_symbol_price_config(symbol: &mut Symbol): &mut AggPriceConfig {
        &mut symbol.price_config
    }

    public(package) fun add_collateral_to_symbol<C>(symbol: &mut Symbol) {
        vec_set::insert(&mut symbol.supported_collaterals, type_name::get<C>());
    }

    public(package) fun remove_collateral_from_symbol<C>(symbol: &mut Symbol) {
        vec_set::remove(&mut symbol.supported_collaterals, &type_name::get<C>());
    }

    public(package) fun set_symbol_status(
        symbol: &mut Symbol,
        open_enabled: bool,
        decrease_enabled: bool,
        liquidate_enabled: bool,
    ) {
        symbol.open_enabled = open_enabled;
        symbol.decrease_enabled = decrease_enabled;
        symbol.liquidate_enabled = liquidate_enabled;
    }

    public(package) fun destroy_symbol(
        symbol: Symbol,
    ): AggPriceConfig {
        // destroy symbol ignores all values and return price config
        let Symbol {
            open_enabled: _,
            decrease_enabled: _,
            liquidate_enabled: _,
            supported_collaterals: _,
            funding_fee_model: _,
            price_config: agg_price_config,

            last_update: _,
            opening_amount: _,
            opening_size: _,
            realised_pnl: _,
            unrealised_funding_fee_value: _,
            acc_funding_rate: _,
        } = symbol;

        agg_price_config
    }

    public(package) fun set_vault_status<C>(vault: &mut Vault<C>, enabled: bool) {
        vault.enabled = enabled;
    }

    public(package) fun set_vault_weight<C>(vault: &mut Vault<C>, weight: u256) {
        vault.weight = decimal::from_raw(weight);
    }

    public(package) fun deposit<C>(
        vault: &mut Vault<C>,
        fee_model: &RebaseFeeModel,
        price: &AggPrice,
        deposit: Balance<C>,
        min_amount_out: u64,
        lp_supply_amount: u64,
        market_value: Decimal,
        vault_value: Decimal,
        total_vaults_value: Decimal,
        total_weight: Decimal,
    ): (u64, Decimal) {
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        let deposit_amount = balance::value(&deposit);
        assert!(deposit_amount > 0, ERR_INVALID_DEPOSIT_AMOUNT);
        let mut deposit_value = agg_price::coins_to_value(price, deposit_amount);

        // handle fee
        let fee_rate = compute_rebase_fee_rate(
            fee_model,
            true,
            decimal::add(vault_value, deposit_value),
            decimal::add(total_vaults_value, deposit_value),
            vault.weight,
            total_weight,
        );
        let fee_value = decimal::mul_with_rate(deposit_value, fee_rate);
        deposit_value = decimal::sub(deposit_value, fee_value);

        balance::join(&mut vault.liquidity, deposit);

        // handle mint
        let mint_amount = if (lp_supply_amount == 0) {
            assert!(decimal::is_zero(&market_value), ERR_UNEXPECTED_MARKET_VALUE);
            decimal::truncate_decimal(deposit_value)
        } else {
            assert!(!decimal::is_zero(&market_value), ERR_UNEXPECTED_MARKET_VALUE);
            decimal::floor_u64(
                decimal::mul_div(
                    deposit_value,
                    decimal::from_u64(lp_supply_amount),
                    market_value,
                )
            )
        };
        assert!(mint_amount >= min_amount_out, ERR_AMOUNT_OUT_TOO_LESS);

        (mint_amount, fee_value)
    }

    public(package) fun admin_add_liquidity_to_vault<C>(
        _a: &AdminCap,
        vault: &mut Vault<C>,
        deposit: Balance<C>,
    ): (u64, u64) {
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        let deposit_amount = balance::value(&deposit);
        assert!(deposit_amount > 0, ERR_INVALID_DEPOSIT_AMOUNT);

        balance::join(&mut vault.liquidity, deposit);

        (deposit_amount, balance::value(&vault.liquidity))
    }

    public(package) fun withdraw<C>(
        vault: &mut Vault<C>,
        fee_model: &RebaseFeeModel,
        price: &AggPrice,
        burn_amount: u64,
        min_amount_out: u64,
        lp_supply_amount: u64,
        market_value: Decimal,
        vault_value: Decimal,
        total_vaults_value: Decimal,
        total_weight: Decimal,
    ): (Balance<C>, Decimal) {
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        assert!(burn_amount > 0, ERR_INVALID_BURN_AMOUNT);

        let mut withdraw_value = decimal::mul_div(
            market_value,
            decimal::from_u64(burn_amount),
            decimal::from_u64(lp_supply_amount),
        );
        assert!(
            decimal::le(&withdraw_value, &vault_value),
            ERR_INSUFFICIENT_SUPPLY,
        );

        // handle fee
        let fee_rate = compute_rebase_fee_rate(
            fee_model,
            false,
            decimal::sub(vault_value, withdraw_value),
            decimal::sub(total_vaults_value, withdraw_value),
            vault.weight,
            total_weight,
        );
        let fee_value = decimal::mul_with_rate(withdraw_value, fee_rate);
        withdraw_value = decimal::sub(withdraw_value, fee_value);

        let withdraw_amount = decimal::floor_u64(
            agg_price::value_to_coins(price, withdraw_value)
        );
        assert!(
            withdraw_amount <= balance::value(&vault.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );
        
        let withdraw = balance::split(&mut vault.liquidity, withdraw_amount);
        assert!(
            balance::value(&withdraw) >= min_amount_out,
            ERR_AMOUNT_OUT_TOO_LESS,
        );

        (withdraw, fee_value)
    }

    public(package) fun swap_in<S>(
        source_vault: &mut Vault<S>,
        model: &RebaseFeeModel,
        source_price: &AggPrice,
        source: Balance<S>,
        source_vault_value: Decimal,
        total_vaults_value: Decimal,
        total_weight: Decimal,
    ): (Decimal, Decimal) {
        assert!(source_vault.enabled, ERR_VAULT_DISABLED);
        let source_amount = balance::value(&source);
        assert!(source_amount > 0, ERR_INVALID_SWAP_AMOUNT);

        balance::join(&mut source_vault.liquidity, source);

        // handle swapping in
        let swap_value = agg_price::coins_to_value(source_price, source_amount);
        let source_fee_rate = compute_rebase_fee_rate(
            model,
            true,
            decimal::add(source_vault_value, swap_value),
            decimal::add(total_vaults_value, swap_value),
            source_vault.weight,
            total_weight,
        );
        let source_fee_value = decimal::mul_with_rate(swap_value, source_fee_rate);

        (
            decimal::sub(swap_value, source_fee_value),
            source_fee_value,
        )
    }

    public(package) fun swap_out<D>(
        dest_vault: &mut Vault<D>,
        model: &RebaseFeeModel,
        dest_price: &AggPrice,
        min_amount_out: u64,
        mut swap_value: Decimal,
        dest_vault_value: Decimal,
        total_vaults_value: Decimal,
        total_weight: Decimal,
    ): (Balance<D>, Decimal) {
        assert!(dest_vault.enabled, ERR_VAULT_DISABLED);

        // handle swapping out
        assert!(
            decimal::lt(&swap_value, &dest_vault_value),
            ERR_INSUFFICIENT_SUPPLY,
        );

        let dest_fee_rate = compute_rebase_fee_rate(
            model,
            false,
            decimal::sub(dest_vault_value, swap_value),
            total_vaults_value,
            dest_vault.weight,
            total_weight,
        );
        let dest_fee_value = decimal::mul_with_rate(swap_value, dest_fee_rate);
        swap_value = decimal::sub(swap_value, dest_fee_value);
        
        let dest_amount = decimal::floor_u64(
            agg_price::value_to_coins(dest_price, swap_value)
        );
        assert!(dest_amount >= min_amount_out, ERR_AMOUNT_OUT_TOO_LESS);
        assert!(
            dest_amount < balance::value(&dest_vault.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        (
            balance::split(&mut dest_vault.liquidity, dest_amount),
            dest_fee_value,
        )
    }

    public(package) fun open_position<C>(
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        fee_config: &FeeConfig,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        position_config: &PositionConfig,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        collateral: &mut Balance<C>,
        collateral_price_threshold: Decimal,
        referral_rate: Rate,
        scard_rebate_rate: Option<Rate>,
        long: bool,
        open_amount: u64,
        reserve_amount: u64,
        lp_supply_amount: Decimal,
        timestamp: u64,
        referrer: address,
    ): OpenPositionResult<C> {
        // Pool errors are no need to be catched
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        assert!(symbol.open_enabled, ERR_OPEN_DISABLED);
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );
        assert!(
            object::id(funding_fee_model) == symbol.funding_fee_model,
            ERR_MISMATCHED_FUNDING_FEE_MODEL,
        );
        assert!(
            vec_set::contains(
                &symbol.supported_collaterals,
                &type_name::get<C>(),
            ),
            ERR_COLLATERAL_NOT_SUPPORTED,
        );
        assert!(
            balance::value(&vault.liquidity) > reserve_amount,
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        // refresh vault
        refresh_vault(vault, reserving_fee_model, timestamp);
        // refresh symbol
        let delta_size = symbol_delta_size(symbol, index_price, long);
        refresh_symbol(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );

        // open position
        let result = position::open_position(
            position_config,
            collateral_price,
            index_price,
            &mut vault.liquidity,
            collateral,
            collateral_price_threshold,
            open_amount,
            reserve_amount,
            vault.acc_reserving_rate,
            symbol.acc_funding_rate,
            timestamp,
        );

        let (position, open_fee, open_fee_amount_dec) =
            position::unwrap_open_position_result(result);
        let open_fee_amount = balance::value(&open_fee);

        // compute rebate
        let referral_rebate_amount: u64 = decimal::floor_u64(decimal::mul_with_rate(open_fee_amount_dec, referral_rate));
        let fee_rebate_amount: u64 = decimal::floor_u64(decimal::mul_with_rate(open_fee_amount_dec, fee::get_fee_rate(fee_config)));
        let scard_rebate_amount: u64 = if (option::is_some(&scard_rebate_rate)) {
            decimal::floor_u64(
                decimal::mul_with_rate(
                    open_fee_amount_dec,
                    *option::borrow<Rate>(&scard_rebate_rate),
                )
            )
        } else {
            0
        };

        // update vault
        vault.reserved_amount = vault.reserved_amount + reserve_amount;
        let liquidity_amount = balance::join(&mut vault.liquidity, open_fee);
        let rebate_amount = referral_rebate_amount + fee_rebate_amount + scard_rebate_amount;
        assert!(
            liquidity_amount > rebate_amount,
            ERR_INSUFFICIENT_LIQUIDITY,
        );
        let referral_rebate = balance::split(&mut vault.liquidity, referral_rebate_amount);
        let fee_rebate = balance::split(&mut vault.liquidity, fee_rebate_amount);
        let scard_rebate = if (scard_rebate_amount > 0) {
            option::some(balance::split(&mut vault.liquidity, scard_rebate_amount))
        } else {
            option::none()
        };

        // update symbol
        symbol.opening_size = decimal::add(
            symbol.opening_size,
            position::position_size(&position),
        );
        symbol.opening_amount = symbol.opening_amount + open_amount;

        let collateral_amount = position::collateral_amount(&position);
        OpenPositionResult {
            position,
            referral_rebate,
            fee_rebate,
            scard_rebate,
            event: OpenPositionSuccessEvent {
                position_config: *position_config,
                collateral_price: agg_price::price_of(collateral_price),
                index_price: agg_price::price_of(index_price),
                open_amount,
                open_fee_amount,
                reserve_amount,
                collateral_amount,
                referral_rebate_amount,
                fee_rebate_amount,
                scard_rebate_amount: if (scard_rebate_amount > 0) {
                    option::some(scard_rebate_amount)
                } else {
                    option::none()
                },
                referrer,
            },
        }
    }

    public(package) fun unwrap_open_position_result<C>(res: OpenPositionResult<C>): (
        Position<C>,
        Balance<C>,
        Balance<C>,
        Option<Balance<C>>,
        OpenPositionSuccessEvent,
    ) {
        let OpenPositionResult {
            position,
            referral_rebate,
            fee_rebate,
            scard_rebate,
            event,
        } = res;

        (position, referral_rebate, fee_rebate, scard_rebate, event)
    }

    public(package) fun decrease_position<C>(
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        fee_config: &FeeConfig,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        collateral_price_threshold: Decimal,
        referral_rate: Rate,
        scard_rebate_rate: Option<Rate>,
        long: bool,
        decrease_amount: u64,
        lp_supply_amount: Decimal,
        timestamp: u64,
        referrer: address,
    ): DecreasePositionResult<C> {
        // Pool errors are no need to be catched
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        assert!(symbol.decrease_enabled, ERR_DECREASE_DISABLED);
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );
        assert!(
            object::id(funding_fee_model) == symbol.funding_fee_model,
            ERR_MISMATCHED_FUNDING_FEE_MODEL,
        );

        // refresh vault
        refresh_vault(vault, reserving_fee_model, timestamp);
        // refresh symbol
        let delta_size = symbol_delta_size(symbol, index_price, long);
        refresh_symbol(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );

        // decrease position
        let result = position::decrease_position(
            position,
            collateral_price,
            index_price,
            collateral_price_threshold,
            long,
            decrease_amount,
            vault.acc_reserving_rate,
            symbol.acc_funding_rate,
            timestamp,
        );

        let (
            closed,
            has_profit,
            settled_amount,
            decreased_reserved_amount,
            decrease_size,
            reserving_fee_amount,
            decrease_fee_value,
            reserving_fee_value,
            funding_fee_value,
            to_vault,
            to_trader,
        ) = position::unwrap_decrease_position_result(result);

        // compute rebate
        let referral_rebate_value = decimal::mul_with_rate(decrease_fee_value, referral_rate);
        let referral_rebate_amount: u64 = decimal::floor_u64(
            agg_price::value_to_coins(collateral_price, referral_rebate_value)
        );

         // compute scard rebate
        let scard_rebate_value = if (option::is_some(&scard_rebate_rate)) {
            decimal::mul_with_rate(decrease_fee_value, *option::borrow<Rate>(&scard_rebate_rate))
        } else {
            decimal::zero()
        };
        let scard_rebate_amount: u64 = decimal::floor_u64(
            agg_price::value_to_coins(collateral_price, scard_rebate_value)
        );

        // compute treasury fee amount
        let fee_rate = fee::get_fee_rate(fee_config);
        let fee_rebate_value = decimal::mul_with_rate(decrease_fee_value, fee_rate);
        let fee_rebate_amount: u64 = decimal::floor_u64(
            agg_price::value_to_coins(collateral_price, fee_rebate_value)
        );
        let rebate_value = decimal::add(
            referral_rebate_value,
            decimal::add(
                fee_rebate_value,
                scard_rebate_value,
            )
        );
        let rebate_amount = fee_rebate_amount + referral_rebate_amount + scard_rebate_amount;

        // update vault
        vault.reserved_amount = vault.reserved_amount - decreased_reserved_amount;
        vault.unrealised_reserving_fee_amount = decimal::sub(
            vault.unrealised_reserving_fee_amount,
            reserving_fee_amount,
        );
        let liquidity_amount = balance::join(&mut vault.liquidity, to_vault);
        assert!(
            liquidity_amount > rebate_amount,
            ERR_INSUFFICIENT_LIQUIDITY,
        );
        let referral_rebate = balance::split(&mut vault.liquidity, referral_rebate_amount);
        let fee_rebate = balance::split(&mut vault.liquidity, fee_rebate_amount);
        let scard_rebate = if (scard_rebate_amount > 0) {
            option::some(balance::split(&mut vault.liquidity, scard_rebate_amount))
        } else {
            option::none()
        };

        // update symbol
        symbol.opening_size = decimal::sub(symbol.opening_size, decrease_size);
        symbol.opening_amount = symbol.opening_amount - decrease_amount;
        symbol.unrealised_funding_fee_value = sdecimal::sub(
            symbol.unrealised_funding_fee_value,
            funding_fee_value,
        );
        let delta_realised_pnl = sdecimal::sub_with_decimal(
            sdecimal::from_decimal(
                !has_profit,
                agg_price::coins_to_value(collateral_price, settled_amount),
            ),
            // exclude: decrease fee - rebate + reserving fee
            decimal::add(
                decimal::sub(decrease_fee_value, rebate_value),
                reserving_fee_value,
            ),
        );
        symbol.realised_pnl = sdecimal::add(symbol.realised_pnl, delta_realised_pnl);

        DecreasePositionResult {
            to_trader,
            referral_rebate,
            fee_rebate,
            scard_rebate,
            event: DecreasePositionSuccessEvent {
                collateral_price: agg_price::price_of(collateral_price),
                index_price: agg_price::price_of(index_price),
                decrease_amount,
                decrease_fee_value,
                reserving_fee_value,
                funding_fee_value,
                delta_realised_pnl,
                closed,
                has_profit,
                settled_amount,
                referral_rebate_amount,
                fee_rebate_amount,
                scard_rebate_amount: if (scard_rebate_amount > 0) {
                    option::some(scard_rebate_amount)
                } else {
                    option::none()
                },
                referrer,
            },
        }
    }

    public(package) fun unwrap_decrease_position_result<C>(res: DecreasePositionResult<C>): (
        Balance<C>,
        Balance<C>,
        Balance<C>,
        Option<Balance<C>>,
        DecreasePositionSuccessEvent,
    ) {
        let DecreasePositionResult {
            to_trader,
            referral_rebate,
            fee_rebate,
            scard_rebate,
            event,
        } = res;

        (to_trader, referral_rebate, fee_rebate, scard_rebate, event)
    }

    public(package) fun decrease_position_v1<C>(
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        fee_config: &FeeConfig,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        collateral_price_threshold: Decimal,
        referral_rate: Rate,
        scard_rebate_rate: Option<Rate>,
        long: bool,
        decrease_amount: u64,
        lp_supply_amount: Decimal,
        instant_exit_fee_config: &PositionInstantExitFeeConfig,
        timestamp: u64,
        referrer: address,
    ): DecreasePositionResultV1<C> {
        // Pool errors are no need to be catched
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        assert!(symbol.decrease_enabled, ERR_DECREASE_DISABLED);
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );
        assert!(
            object::id(funding_fee_model) == symbol.funding_fee_model,
            ERR_MISMATCHED_FUNDING_FEE_MODEL,
        );

        // refresh vault
        refresh_vault(vault, reserving_fee_model, timestamp);
        // refresh symbol
        let delta_size = symbol_delta_size(symbol, index_price, long);
        refresh_symbol(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );

        // decrease position with instant exit fee support
        let result = position::decrease_position_v1(
            position,
            collateral_price,
            index_price,
            collateral_price_threshold,
            long,
            decrease_amount,
            vault.acc_reserving_rate,
            symbol.acc_funding_rate,
            instant_exit_fee_config,
            timestamp,
        );

        let (
            closed,
            has_profit,
            settled_amount,
            decreased_reserved_amount,
            decrease_size,
            reserving_fee_amount,
            decrease_fee_value,
            reserving_fee_value,
            funding_fee_value,
            instant_exit_fee_value,
            instant_exit_fee_tier,
            to_vault,
            to_trader,
        ) = position::unwrap_decrease_position_result_v1(result);

        // compute rebate
        let referral_rebate_value = decimal::mul_with_rate(decrease_fee_value, referral_rate);
        let referral_rebate_amount: u64 = decimal::floor_u64(
            agg_price::value_to_coins(collateral_price, referral_rebate_value)
        );

        // compute scard rebate
        let scard_rebate_value = if (option::is_some(&scard_rebate_rate)) {
            decimal::mul_with_rate(decrease_fee_value, *option::borrow<Rate>(&scard_rebate_rate))
        } else {
            decimal::zero()
        };
        let scard_rebate_amount: u64 = decimal::floor_u64(
            agg_price::value_to_coins(collateral_price, scard_rebate_value)
        );

        // compute treasury fee amount
        let fee_rate = fee::get_fee_rate(fee_config);
        let fee_rebate_value = decimal::mul_with_rate(decrease_fee_value, fee_rate);
        let fee_rebate_amount: u64 = decimal::floor_u64(
            agg_price::value_to_coins(collateral_price, fee_rebate_value)
        );
        let rebate_value = decimal::add(
            referral_rebate_value,
            decimal::add(
                fee_rebate_value,
                scard_rebate_value,
            )
        );
        let rebate_amount = fee_rebate_amount + referral_rebate_amount + scard_rebate_amount;

        // update vault
        vault.reserved_amount = vault.reserved_amount - decreased_reserved_amount;
        vault.unrealised_reserving_fee_amount = decimal::sub(
            vault.unrealised_reserving_fee_amount,
            reserving_fee_amount,
        );
        let liquidity_amount = balance::join(&mut vault.liquidity, to_vault);
        assert!(
            liquidity_amount > rebate_amount,
            ERR_INSUFFICIENT_LIQUIDITY,
        );
        let referral_rebate = balance::split(&mut vault.liquidity, referral_rebate_amount);
        let fee_rebate = balance::split(&mut vault.liquidity, fee_rebate_amount);
        let scard_rebate = if (scard_rebate_amount > 0) {
            option::some(balance::split(&mut vault.liquidity, scard_rebate_amount))
        } else {
            option::none()
        };

        // update symbol
        symbol.opening_size = decimal::sub(symbol.opening_size, decrease_size);
        symbol.opening_amount = symbol.opening_amount - decrease_amount;
        symbol.unrealised_funding_fee_value = sdecimal::sub(
            symbol.unrealised_funding_fee_value,
            funding_fee_value,
        );
        let delta_realised_pnl = sdecimal::sub_with_decimal(
            sdecimal::from_decimal(
                !has_profit,
                agg_price::coins_to_value(collateral_price, settled_amount),
            ),
            // exclude: decrease fee - rebate + reserving fee + instant exit fee
            decimal::add(
                decimal::add(
                    decimal::sub(decrease_fee_value, rebate_value),
                    reserving_fee_value,
                ),
                instant_exit_fee_value,
            ),
        );
        symbol.realised_pnl = sdecimal::add(symbol.realised_pnl, delta_realised_pnl);

        DecreasePositionResultV1 {
            to_trader,
            referral_rebate,
            fee_rebate,
            scard_rebate,
            event: DecreasePositionSuccessEventV1 {
                collateral_price: agg_price::price_of(collateral_price),
                index_price: agg_price::price_of(index_price),
                decrease_amount,
                decrease_fee_value,
                reserving_fee_value,
                funding_fee_value,
                instant_exit_fee_value,
                instant_exit_fee_tier,
                delta_realised_pnl,
                closed,
                has_profit,
                settled_amount,
                referral_rebate_amount,
                fee_rebate_amount,
                scard_rebate_amount: if (scard_rebate_amount > 0) {
                    option::some(scard_rebate_amount)
                } else {
                    option::none()
                },
                referrer,
            },
        }
    }

    public(package) fun unwrap_decrease_position_result_v1<C>(res: DecreasePositionResultV1<C>): (
        Balance<C>,
        Balance<C>,
        Balance<C>,
        Option<Balance<C>>,
        DecreasePositionSuccessEventV1,
    ) {
        let DecreasePositionResultV1 {
            to_trader,
            referral_rebate,
            fee_rebate,
            scard_rebate,
            event,
        } = res;

        (to_trader, referral_rebate, fee_rebate, scard_rebate, event)
    }

    public(package) fun decrease_reserved_from_position<C>(
        vault: &mut Vault<C>,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        decrease_amount: u64,
        timestamp: u64,
    ): DecreaseReservedFromPositionEvent {
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );

        // refresh vault
        refresh_vault(vault, reserving_fee_model, timestamp);

        let decreased_reserved = position::decrease_reserved_from_position(
            position,
            decrease_amount,
            vault.acc_reserving_rate,
        );

        // update vault
        vault.reserved_amount = vault.reserved_amount - decrease_amount;
        let _ = balance::join(&mut vault.liquidity, decreased_reserved);

        DecreaseReservedFromPositionEvent { decrease_amount }
    }

    public(package) fun pledge_in_position<C>(
        position: &mut Position<C>,
        pledge: Balance<C>,
    ): PledgeInPositionEvent {
        let pledge_amount = balance::value(&pledge);
        position::pledge_in_position(position, pledge);

        // there is no need to refresh vault and symbol here

        PledgeInPositionEvent { pledge_amount }
    }

    public(package) fun redeem_from_position<C>(
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        long: bool,
        redeem_amount: u64,
        lp_supply_amount: Decimal,
        timestamp: u64,
    ): (Balance<C>, RedeemFromPositionEvent) {
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );
        assert!(
            object::id(funding_fee_model) == symbol.funding_fee_model,
            ERR_MISMATCHED_FUNDING_FEE_MODEL,
        );

        // refresh vault
        refresh_vault(vault, reserving_fee_model, timestamp);
        // refresh symbol
        let delta_size = symbol_delta_size(symbol, index_price, long);
        refresh_symbol(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );

        // redeem
        let redeem = position::redeem_from_position(
            position,
            collateral_price,
            index_price,
            long,
            redeem_amount,
            vault.acc_reserving_rate,
            symbol.acc_funding_rate,
            timestamp,
        );

        let event = RedeemFromPositionEvent {
            collateral_price: agg_price::price_of(collateral_price),
            index_price: agg_price::price_of(index_price),
            redeem_amount,    
        };

        (redeem, event)
    }

    public(package) fun liquidate_position<C>(
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        long: bool,
        lp_supply_amount: Decimal,
        timestamp: u64,
        liquidator: address,
    ): (Balance<C>, LiquidatePositionEvent) {
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        assert!(symbol.liquidate_enabled, ERR_LIQUIDATE_DISABLED);
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );
        assert!(
            object::id(funding_fee_model) == symbol.funding_fee_model,
            ERR_MISMATCHED_FUNDING_FEE_MODEL,
        );

        // refresh vault
        refresh_vault(vault, reserving_fee_model, timestamp);
        // refresh symbol
        let delta_size = symbol_delta_size(symbol, index_price, long);
        refresh_symbol(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );

        let (
            liquidator_bonus_amount,
            trader_loss_amount,
            position_amount,
            reserved_amount,
            position_size,
            reserving_fee_amount,
            reserving_fee_value,
            funding_fee_value,
            to_vault,
            to_liquidator,
        ) = position::liquidate_position(
            position,
            collateral_price,
            index_price,
            long,
            vault.acc_reserving_rate,
            symbol.acc_funding_rate,
        );

        // update vault
        vault.reserved_amount = vault.reserved_amount - reserved_amount;
        vault.unrealised_reserving_fee_amount = decimal::sub(
            vault.unrealised_reserving_fee_amount,
            reserving_fee_amount,
        );
        let _ = balance::join(&mut vault.liquidity, to_vault);

        // update symbol
        symbol.opening_size = decimal::sub(symbol.opening_size, position_size);
        symbol.opening_amount = symbol.opening_amount - position_amount;
        symbol.unrealised_funding_fee_value = sdecimal::sub(
            symbol.unrealised_funding_fee_value,
            funding_fee_value,
        );
        let delta_realised_pnl = sdecimal::sub_with_decimal(
            sdecimal::from_decimal(
                true,
                agg_price::coins_to_value(
                    collateral_price,
                    trader_loss_amount,
                ),
            ),
            // exclude reserving fee
            reserving_fee_value,
        );
        symbol.realised_pnl = sdecimal::add(symbol.realised_pnl, delta_realised_pnl);

        let event = LiquidatePositionEvent {
            liquidator,
            collateral_price: agg_price::price_of(collateral_price),
            index_price: agg_price::price_of(index_price),
            position_size,
            reserving_fee_value,
            funding_fee_value,
            delta_realised_pnl,
            loss_amount: trader_loss_amount,
            liquidator_bonus_amount,
            liquidation_amount: position_amount,
        };

        (to_liquidator, event)
    }

    public(package) fun force_settle_position<C>(
        adminCap: &AdminCap,
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        position: &mut Position<C>,
    ): Balance<C> {
        let (reserved, reserved_amount, reserving_fee_amount, funding_fee_value, collateral, position_amount, position_size) =
            position::force_settle(adminCap, position, vault.acc_reserving_rate, symbol.acc_funding_rate);

        // we are updating unrelalized funding fee value on symbol too
        // this won't onverflow since decimal substraction assumes u256
        symbol.opening_size = decimal::sub(symbol.opening_size, position_size);
        symbol.opening_amount = symbol.opening_amount - position_amount;
        symbol.unrealised_funding_fee_value = sdecimal::sub(
            symbol.unrealised_funding_fee_value,
            funding_fee_value,
        );

        // update vault's reserved_amount and unrealised_reserving_fee_amount
        vault.reserved_amount = vault.reserved_amount - reserved_amount;
        vault.unrealised_reserving_fee_amount = decimal::sub(
            vault.unrealised_reserving_fee_amount,
            reserving_fee_amount,
        );

        // return reserved back to vault
        let _ = balance::join(&mut vault.liquidity, reserved);

        collateral
    }

    public(package) fun valuate_vault<C>(
        vault: &mut Vault<C>,
        reserving_fee_model: &ReservingFeeModel,
        price: &AggPrice,
        timestamp: u64,
    ): Decimal {
        assert!(vault.enabled, ERR_VAULT_DISABLED);
        assert!(
            object::id(reserving_fee_model) == vault.reserving_fee_model,
            ERR_MISMATCHED_RESERVING_FEE_MODEL,
        );

        refresh_vault(vault, reserving_fee_model, timestamp);
        agg_price::coins_to_value(
            price,
            decimal::floor_u64(vault_supply_amount(vault)),
        )
    }

    public(package) fun valuate_symbol(
        symbol: &mut Symbol,
        funding_fee_model: &FundingFeeModel,
        price: &AggPrice,
        long: bool,
        lp_supply_amount: Decimal,
        timestamp: u64,
    ): SDecimal {
        assert!(
            object::id(funding_fee_model) == symbol.funding_fee_model,
            ERR_MISMATCHED_FUNDING_FEE_MODEL,
        );

        let delta_size = symbol_delta_size(symbol, price, long);
        refresh_symbol(
            symbol,
            funding_fee_model,
            delta_size,
            lp_supply_amount,
            timestamp,
        );
        sdecimal::add(delta_size, symbol.unrealised_funding_fee_value)
    }
}
