module zo_core::orders {
    use std::type_name::{ Self };
    use sui::balance::{Self, Balance};

    use zo_core::rate::Rate;
    use zo_core::decimal::{Self, Decimal};
    use zo_core::agg_price::{Self, AggPrice};
    use zo_core::position::{
        Position,
        PositionConfig,
        PositionInstantExitFeeConfig
    };
    use zo_core::model::{
        ReservingFeeModel,
        FundingFeeModel
    };
    use zo_core::fee::{ FeeConfig };
    use zo_core::pool::{
        Self,
        Vault,
        Symbol,
        OpenPositionResult,
        DecreasePositionResult,
        DecreasePositionResultV1
    };

    // === Errors ===
    const ERR_ORDER_ALREADY_EXECUTED: u64 = 301;
    const ERR_INDEX_PRICE_NOT_TRIGGERED: u64 = 302;
    const ERR_INVALID_FEE_COIN: u64 = 303;

    public struct OpenPositionOrder<phantom C, phantom F> has store {
        executed: bool,
        created_at: u64,
        open_amount: u64,
        reserve_amount: u64,
        limited_index_price: Decimal,
        collateral_price_threshold: Decimal,
        position_config: PositionConfig,
        collateral: Balance<C>,
        fee: Balance<F>,
        scard_id: Option<ID>,
        scard_rebate_rate: Option<Rate>,
        referrer: address,
    }

    public struct DecreasePositionOrder<phantom F> has store {
        executed: bool,
        created_at: u64,
        take_profit: bool,
        decrease_amount: u64,
        limited_index_price: Decimal,
        collateral_price_threshold: Decimal,
        fee: Balance<F>,
        scard_id: Option<ID>,
        scard_rebate_rate: Option<Rate>,
        referrer: address,
    }

    // === Events ===

    public struct CreateOpenPositionOrderEvent has copy, drop {
        open_amount: u64,
        reserve_amount: u64,
        limited_index_price: Decimal,
        collateral_price_threshold: Decimal,
        position_config: PositionConfig,
        collateral_amount: u64,
        fee_amount: u64,
        scard_id: Option<ID>,
        scard_rebate_rate: Option<Rate>,
    }

    public struct CreateDecreasePositionOrderEvent has copy, drop {
        take_profit: bool,
        decrease_amount: u64,
        limited_index_price: Decimal,
        collateral_price_threshold: Decimal,
        fee_amount: u64,
        scard_id: Option<ID>,
        scard_rebate_rate: Option<Rate>,
    }

    /// package function to create open position order
    /// @param timestamp: u64, timestamp of create open position order
    /// @param open_amount: u64, amount of open position
    /// @param reserve_amount: u64, amount of reserve
    /// @param limited_index_price: Decimal, limited index price
    /// @param collateral_price_threshold: Decimal, collateral price threshold
    /// @param position_config: PositionConfig, position config
    /// @param collateral: Balance<C>, collateral balance
    /// @param fee: Balance<F>, fee balance, ReservingFeeModel
    /// @param scard_id: Option<ID>, optional SudoCard ID
    /// @param scard_rebate_rate: Option<Rate>, optional SudoCard rebate rate
    public(package) fun new_open_position_order<C, F>(
        timestamp: u64,
        open_amount: u64,
        reserve_amount: u64,
        limited_index_price: Decimal,
        collateral_price_threshold: Decimal,
        position_config: PositionConfig,
        collateral: Balance<C>,
        fee: Balance<F>,
        scard_id: Option<ID>,
        scard_rebate_rate: Option<Rate>,
        referrer: address,
    ): (
        OpenPositionOrder<C, F>,
        CreateOpenPositionOrderEvent
    ) {
        // fee coin type has to be the same as collateral
        assert!(
            type_name::get<C>() == type_name::get<F>(),
            ERR_INVALID_FEE_COIN
        );

        let event = CreateOpenPositionOrderEvent {
            open_amount,
            reserve_amount,
            limited_index_price,
            collateral_price_threshold,
            position_config,
            collateral_amount: balance::value(&collateral),
            fee_amount: balance::value(&fee),
            scard_id,
            scard_rebate_rate,
        };
        let order = OpenPositionOrder {
            executed: false,
            created_at: timestamp,
            open_amount,
            reserve_amount,
            limited_index_price,
            collateral_price_threshold,
            position_config,
            collateral,
            fee,
            scard_id,
            scard_rebate_rate,
            referrer,
        };

        (order, event)
    }

    /// package function to create decrease position order
    /// @param timestamp: u64, timestamp of create decrease position order
    /// @param take_profit: bool, take profit
    /// @param decrease_amount: u64, amount of decrease position
    /// @param limited_index_price: Decimal, limited index price
    /// @param collateral_price_threshold: Decimal, collateral price threshold
    /// @param fee: Balance<F>, fee balance, ReservingFeeModel
    /// @param scard_id: Option<ID>, optional SudoCard ID
    /// @param scard_rebate_rate: Option<Rate>, optional SudoCard rebate rate
    public(package) fun new_decrease_position_order<F>(
        timestamp: u64,
        take_profit: bool,
        decrease_amount: u64,
        limited_index_price: Decimal,
        collateral_price_threshold: Decimal,
        fee: Balance<F>,
        scard_id: Option<ID>,
        scard_rebate_rate: Option<Rate>,
        referrer: address,
    ): (
        DecreasePositionOrder<F>,
        CreateDecreasePositionOrderEvent
    ) {
        let event = CreateDecreasePositionOrderEvent {
            take_profit,
            decrease_amount,
            limited_index_price,
            collateral_price_threshold,
            fee_amount: balance::value(&fee),
            scard_id,
            scard_rebate_rate,
        };
        let order = DecreasePositionOrder {
            executed: false,
            created_at: timestamp,
            take_profit,
            decrease_amount,
            limited_index_price,
            collateral_price_threshold,
            fee,
            scard_id,
            scard_rebate_rate,
            referrer,
        };

        (order, event)
    }

    /// package function to execute open position order
    /// @param order: &mut OpenPositionOrder<C, F>, open position order
    /// @param vault: &mut Vault<C>, vault
    /// @param symbol: &mut Symbol, symbol
    /// @param reserving_fee_model: &ReservingFeeModel, reserving fee model
    /// @param funding_fee_model: &FundingFeeModel, funding fee model
    /// @param collateral_price: &AggPrice, collateral price
    /// @param index_price: &AggPrice, index price
    /// @param rebate_rate: Rate, rebate rate
    /// @param long: bool, long
    /// @param lp_supply_amount: Decimal, lp supply amount
    /// @param timestamp: u64, timestamp
    public(package) fun execute_open_position_order<C, F>(
        order: &mut OpenPositionOrder<C, F>,
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        fee_config: &FeeConfig,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        referral_rate: Rate,
        long: bool,
        lp_supply_amount: Decimal,
        timestamp: u64,
    ): (OpenPositionResult<C>, Balance<F>) {
        assert!(
            !order.executed,
            ERR_ORDER_ALREADY_EXECUTED
        );
        if (long) {
            assert!(
                decimal::le(
                    &agg_price::price_of(index_price),
                    &order.limited_index_price
                ),
                ERR_INDEX_PRICE_NOT_TRIGGERED,
            );
        } else {
            assert!(
                decimal::ge(
                    &agg_price::price_of(index_price),
                    &order.limited_index_price
                ),
                ERR_INDEX_PRICE_NOT_TRIGGERED,
            );
        };

        // update order status
        order.executed = true;
        // withdraw fee
        let fee = balance::withdraw_all(&mut order.fee);

        // open position in pool
        let limited_index_price = agg_price::from_price(
            pool::symbol_price_config(symbol),
            order.limited_index_price,
        );
        let result = pool::open_position(
            vault,
            symbol,
            fee_config,
            reserving_fee_model,
            funding_fee_model,
            &order.position_config,
            collateral_price,
            &limited_index_price,
            &mut order.collateral,
            order.collateral_price_threshold,
            referral_rate,
            order.scard_rebate_rate,
            long,
            order.open_amount,
            order.reserve_amount,
            lp_supply_amount,
            timestamp,
            order.referrer,
        );

        (result, fee)
    }

    /// package function to destroy open position order
    /// @param order: OpenPositionOrder<C, F>, open position order
    public(package) fun destroy_open_position_order<C, F>(order: OpenPositionOrder<C, F>,)
        : (
        Balance<C>, Balance<F>
    ) {
        let OpenPositionOrder {
            executed: _,
            created_at: _,
            open_amount: _,
            reserve_amount: _,
            limited_index_price: _,
            collateral_price_threshold: _,
            position_config: _,
            collateral,
            fee,
            scard_id: _,
            scard_rebate_rate: _,
            referrer: _,
        } = order;

        (collateral, fee)
    }

    /// execute decrease position order
    /// @param order: &mut DecreasePositionOrder<F>, decrease position order
    /// @param vault: &mut Vault<C>, vault
    /// @param symbol: &mut Symbol, symbol
    /// @param fee_config: &FeeConfig, fee config
    /// @param position: &mut Position<C>, position
    /// @param reserving_fee_model: &ReservingFeeModel, reserving fee model
    /// @param funding_fee_model: &FundingFeeModel, funding fee model
    /// @param collateral_price: &AggPrice, collateral price
    /// @param index_price: &AggPrice, index price
    /// @param referral_rate: Rate, referrer rate
    /// @param long: bool, long
    /// @param lp_supply_amount: Decimal, lp supply amount
    /// @param timestamp: u64, timestamp
    public(package) fun execute_decrease_position_order<C, F>(
        order: &mut DecreasePositionOrder<F>,
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        fee_config: &FeeConfig,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        referral_rate: Rate,
        long: bool,
        lp_supply_amount: Decimal,
        timestamp: u64,
    ): (
        DecreasePositionResult<C>,
        Balance<F>
    ) {
        assert!(
            !order.executed,
            ERR_ORDER_ALREADY_EXECUTED
        );
        if ((long && order.take_profit) || (!long && !order.take_profit)) {
            assert!(
                decimal::ge(
                    &agg_price::price_of(index_price),
                    &order.limited_index_price
                ),
                ERR_INDEX_PRICE_NOT_TRIGGERED,
            );
        } else {
            assert!(
                decimal::le(
                    &agg_price::price_of(index_price),
                    &order.limited_index_price
                ),
                ERR_INDEX_PRICE_NOT_TRIGGERED,
            );
        };

        // update order status
        order.executed = true;
        // withdraw fee
        let fee = balance::withdraw_all(&mut order.fee);
        // decrease position in pool
        let limited_index_price = agg_price::from_price(
            pool::symbol_price_config(symbol),
            order.limited_index_price,
        );
        let result = pool::decrease_position(
            vault,
            symbol,
            fee_config,
            position,
            reserving_fee_model,
            funding_fee_model,
            collateral_price,
            &limited_index_price,
            order.collateral_price_threshold,
            referral_rate,
            order.scard_rebate_rate,
            long,
            order.decrease_amount,
            lp_supply_amount,
            timestamp,
            order.referrer,
        );

        (result, fee)
    }

    /// execute decrease position order v1 with instant exit fee support
    /// @param order: &mut DecreasePositionOrder<F>, decrease position order
    /// @param vault: &mut Vault<C>, vault
    /// @param symbol: &mut Symbol, symbol
    /// @param fee_config: &FeeConfig, fee config
    /// @param position: &mut Position<C>, position
    /// @param reserving_fee_model: &ReservingFeeModel, reserving fee model
    /// @param funding_fee_model: &FundingFeeModel, funding fee model
    /// @param collateral_price: &AggPrice, collateral price
    /// @param index_price: &AggPrice, index price
    /// @param referral_rate: Rate, referrer rate
    /// @param long: bool, long
    /// @param lp_supply_amount: Decimal, lp supply amount
    /// @param instant_exit_fee_config: &PositionInstantExitFeeConfig, instant exit fee config
    /// @param timestamp: u64, timestamp
    public(package) fun execute_decrease_position_order_v1<C, F>(
        order: &mut DecreasePositionOrder<F>,
        vault: &mut Vault<C>,
        symbol: &mut Symbol,
        fee_config: &FeeConfig,
        position: &mut Position<C>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_price: &AggPrice,
        index_price: &AggPrice,
        referral_rate: Rate,
        long: bool,
        lp_supply_amount: Decimal,
        instant_exit_fee_config: &PositionInstantExitFeeConfig,
        timestamp: u64,
    ): (
        DecreasePositionResultV1<C>,
        Balance<F>
    ) {
        assert!(
            !order.executed,
            ERR_ORDER_ALREADY_EXECUTED
        );
        if ((long && order.take_profit) || (!long && !order.take_profit)) {
            assert!(
                decimal::ge(
                    &agg_price::price_of(index_price),
                    &order.limited_index_price
                ),
                ERR_INDEX_PRICE_NOT_TRIGGERED,
            );
        } else {
            assert!(
                decimal::le(
                    &agg_price::price_of(index_price),
                    &order.limited_index_price
                ),
                ERR_INDEX_PRICE_NOT_TRIGGERED,
            );
        };

        // update order status
        order.executed = true;
        // withdraw fee
        let fee = balance::withdraw_all(&mut order.fee);
        // decrease position in pool with instant exit fee support
        let limited_index_price = agg_price::from_price(
            pool::symbol_price_config(symbol),
            order.limited_index_price,
        );
        let result = pool::decrease_position_v1(
            vault,
            symbol,
            fee_config,
            position,
            reserving_fee_model,
            funding_fee_model,
            collateral_price,
            &limited_index_price,
            order.collateral_price_threshold,
            referral_rate,
            order.scard_rebate_rate,
            long,
            order.decrease_amount,
            lp_supply_amount,
            instant_exit_fee_config,
            timestamp,
            order.referrer,
        );

        (result, fee)
    }

    /// package function to destroy decrease position order
    /// @param order: DecreasePositionOrder<F>, decrease position order
    public(package) fun destroy_decrease_position_order<F>(order: DecreasePositionOrder<F>,)
        : Balance<F> {
        let DecreasePositionOrder {
            executed: _,
            created_at: _,
            take_profit: _,
            decrease_amount: _,
            limited_index_price: _,
            collateral_price_threshold: _,
            fee,
            scard_id: _,
            scard_rebate_rate: _,
            referrer: _,
        } = order;

        fee
    }

    // Getter for scard_id in OpenPositionOrder
    public(package) fun get_scard_id_from_open_order<C, F>(order: &OpenPositionOrder<C, F>)
        : &Option<ID> {
        &order.scard_id
    }

    // Getter for scard_id in DecreasePositionOrder
    public(package) fun get_scard_id_from_decrease_order<F>(order: &DecreasePositionOrder<F>)
        : &Option<ID> {
        &order.scard_id
    }
}
