module zo_core::market {
    use std::type_name::{Self, TypeName};

    use sui::event;
    use sui::bag::{Self, Bag};
    use sui::table::{Self, Table};
    use sui::clock::{Self, Clock};
    use sui::vec_set::{Self, VecSet};
    use sui::vec_map::{Self, VecMap};
    use sui::balance::{Self, Balance, Supply};
    use sui::coin::{Self, Coin, CoinMetadata};
    use sui::dynamic_object_field::{Self};

    use sudo_nft::card::{SudoCard};

    use pyth::price_info::{Self, PriceInfoObject as PythFeeder};

    use zo_core::admin::AdminCap;
    use zo_core::rate::{Self, Rate};
    use zo_core::referral::{Self, Referral};
    use zo_core::decimal::{Self, Decimal};
    use zo_core::sdecimal::{Self, SDecimal};
    use zo_core::agg_price::{Self, AggPrice};
    use zo_core::position::{Self, Position, PositionConfig, PositionInstantExitFeeConfig};
    use zo_core::model::{
        Self, RebaseFeeModel, ReservingFeeModel, FundingFeeModel,
    };
    use zo_core::orders::{
        Self, OpenPositionOrder, DecreasePositionOrder,
    };
    use zo_core::pool::{Self, Vault, Symbol};
    use zo_core::fee::{Self, FeeConfig};
    use zo_core::scard::{Self};

    // === Objects ===

    /// `Market` is the core storage of the protocol.
    public struct Market<phantom L> has key {
        id: UID,

        // `disabled_functions` is a set of functions that are disabled.
        disabled_functions: VecSet<FunctionMask<L>>,

        // `vaults_locked` is a flag to indicate if the vaults are locked.
        vaults_locked: bool,

        // `symbols_locked` is a flag to indicate if the symbols are locked.
        symbols_locked: bool,

        // `referral_rate` is the referral rate of the market.
        referral_rate: Rate,

        // `rebase_fee_model` is the rebase fee model of the market.
        rebase_fee_model: ID,

        // `referrals` is the table of referrals.
        referrals: Table<address, Referral>,

        // `vaults` is the bag of vaults.
        vaults: Bag,

        // `symbols` is the bag of symbols.
        symbols: Bag,

        // `positions` is the bag of positions.
        positions: Bag,

        // `orders` is the bag of orders.
        orders: Bag,

        // `lp_supply` is the supply of the liquidity provider token - zlp.
        lp_supply: Supply<L>,

        // `version` is the version of the package.
        version: u64,
    }

    // `FunctionMask` is a bit mask for function name.
    // The bit mask is used to check if the function is enabled.
    public struct FunctionMask<phantom L> has copy, drop, store {
        name: u8,
    }

    public struct SymbolConfig has key, store {
        id: UID,
        max_opening_size: Decimal,
        max_opening_size_enabled: bool,
        max_opening_size_per_position: Decimal,
        max_opening_size_per_position_enabled: bool,
        instant_exit_fee_config: PositionInstantExitFeeConfig,
    }

    // `WrappedPositionConfig` is a wrapper for position config.
    // Currently, all users share a public object of position config. But we
    // might support a customized position config for each user in future.
    #[allow(unused_field)]
    public struct WrappedPositionConfig<phantom I, phantom D> has key {
        id: UID,

        // `enabled` is a a reserved field, to be used when upgrading
        // in case of emergency.
        enabled: bool,
        inner: PositionConfig,
    }

    // `PositionCap` is designed to to facilitate the dapp
    // to retrieve the positions owned by the user.
    public struct PositionCap<phantom C, phantom I, phantom D> has key {
        id: UID,
    }

    // `OrderCap` is designed to to facilitate the dapp
    // to retrieve the delegate orders created by the user.
    public struct OrderCap<phantom C, phantom I, phantom D, phantom F> has key {
        id: UID,

        position_id: Option<ID>,
    }

    // === Tag structs ===

    /// `LONG` is a tag struct to indicate the direction of a position is long.
    public struct LONG has drop {}
    /// `SHORT` is a tag struct to indicate the direction of a position is short.
    public struct SHORT has drop {}
    /// `VaultName` is a tag struct to indicate the vault with collateral coin type.
    public struct VaultName<phantom C> has copy, drop, store {}
    /// `SymbolName` is a tag struct to indicate the symbol with index coin type and direction.
    public struct SymbolName<phantom I, phantom D> has copy, drop, store {}
    /// `PositionName` is a tag struct to indicate the position with collateral coin type,
    /// index coin type, direction, position cap id and owner.
    public struct PositionName<phantom C, phantom I, phantom D> has copy, drop, store {
        id: ID,
        owner: address,
    }
    /// `OrderName` is a tag struct to indicate the open position order with collateral coin type,
    /// index coin type, direction, fee coin type, order id, owner and position id.
    public struct OrderName<
        phantom C,
        phantom I,
        phantom D,
        phantom F,
    > has copy, drop, store {
        id: ID,
        owner: address,
        position_id: Option<ID>,
    }

    // === Events ===

    public struct MarketCreated has copy, drop {
        referrals_parent: ID,
        vaults_parent: ID,
        symbols_parent: ID,
        positions_parent: ID,
        orders_parent: ID,
        version: u64,
    }

    public struct FunctionStatusUpdated has copy, drop {
        func_name: u8,
        enabled: bool,
    }

    public struct VaultCreated<phantom C> has copy, drop {}

    public struct SymbolCreated<phantom I, phantom D> has copy, drop {}

    public struct SymbolRemoved<phantom I, phantom D> has copy, drop {}

    public struct CollateralAdded<phantom C, phantom I, phantom D> has copy, drop {}

    public struct CollateralRemoved<phantom C, phantom I, phantom D> has copy, drop {}

    public struct SymbolStatusUpdated<phantom I, phantom D> has copy, drop {
        open_enabled: bool,
        decrease_enabled: bool,
        liquidate_enabled: bool,
    }

    public struct VaultStatusUpdated has copy, drop {
        enabled: bool,
    }

    public struct FeeConfigUpdated<phantom L> has copy, drop {
        fee_rate_percent: u8,
        fee_collector: address,
    }

    public struct VaultFeederUpdated<phantom C> has copy, drop {
        vault_name: VaultName<C>,
        feeder: ID,
    }

    public struct VaultWeightUpdated<phantom C> has copy, drop {
        vault_name: VaultName<C>,
        weight: u256,
    }

    public struct SymbolFeederUpdated<phantom I, phantom D> has copy, drop {
        symbol_name: SymbolName<I, D>,
        feeder: ID,
    }

    public struct SymbolAggPriceConfigParamsUpdated<phantom I, phantom D> has copy, drop {
        symbol_name: SymbolName<I, D>,
        max_interval: u64,
        max_price_confidence: u64,
    }

    public struct ForcePositionCleared<phantom C, phantom I, phantom D> has copy, drop {
        position_name: PositionName<C, I, D>,
    }

    public struct PositionConfigReplaced<phantom I, phantom D> has copy, drop {
        max_leverage: u64,
        min_holding_duration: u64,
        max_reserved_multiplier: u64,
        min_collateral_value: u256,
        min_order_fee_value: u256,
        open_fee_bps: u128,
        decrease_fee_bps: u128,
        liquidation_threshold: u128,
        liquidation_bonus: u128,
    }

    #[allow(unused_field)]
    public struct ReferralRateUpdated has copy, drop {
        referral_rate: Rate,
    }

    public struct ReferralAdded has copy, drop {
        owner: address,
        referrer: address,
        referral_rate: Rate,
    }

    public struct PositionClaimed<N: copy + drop, E: copy + drop> has copy, drop {
        position_name: Option<N>,
        event: E,
    }

    // Event emitted when a position is forcefully settled
    public struct ForcePositionSettled<phantom C, phantom I, phantom D> has copy, drop {
        position_name: PositionName<C, I, D>,
        timestamp: u64,
    }

    public struct AdminLiquidityAdded<phantom C> has copy, drop {
        depositer: address,
        deposit_amount: u64,
        after_liquidity: u64,
    }

    public struct Deposited<phantom C> has copy, drop {
        minter: address,
        price: Decimal,
        deposit_amount: u64,
        mint_amount: u64,
        fee_value: Decimal,
        referrer: address,
    }

    public struct Withdrawn<phantom C> has copy, drop {
        burner: address,
        price: Decimal,
        withdraw_amount: u64,
        burn_amount: u64,
        fee_value: Decimal,
    }

    public struct Swapped<phantom S, phantom D> has copy, drop {
        swapper: address,
        source_price: Decimal,
        dest_price: Decimal,
        source_amount: u64,
        dest_amount: u64,
        fee_value: Decimal,
    }

    #[allow(unused_field)]
    public struct OrderCreated<N: copy + drop, E: copy + drop> has copy, drop {
        order_name: N,
        event: E,
    }

    public struct OrderExecuted<N: copy + drop, PC: copy + drop> has copy, drop {
        executor: address,
        order_name: N,
        claim: PC,
    }

    public struct OrderCleared<N: copy + drop> has copy, drop {
        order_name: N,
    }

    public struct VaultInfo has drop {
        price: AggPrice,
        value: Decimal,
    }

    // === Hot Potato ===

    public struct VaultsValuation {
        timestamp: u64,
        num: u64,
        handled: VecMap<TypeName, VaultInfo>,
        total_weight: Decimal,
        value: Decimal,
    }

    public struct SymbolsValuation {
        timestamp: u64,
        num: u64,
        lp_supply_amount: Decimal,
        handled: VecSet<TypeName>,
        value: SDecimal,
    }

    // Package Version
    const PACKAGE_VERSION: u64 = 2;

    // === Errors ===
    const ERR_FUNCTION_VERSION_EXPIRED: u64 = 10001;
    const ERR_MARKET_ALREADY_LOCKED: u64 = 10002;
    const ERR_SYMBOLS_ALREADY_LOCKED: u64 = 10003;
    const ERR_VAULTS_ALREADY_LOCKED: u64 = 10004;
    // referral errors
    const ERR_ALREADY_HAS_REFERRAL: u64 = 10005;
    // perpetual trading errors
    const ERR_INVALID_DIRECTION: u64 = 10006;
    const ERR_CAN_NOT_CREATE_ORDER: u64 = 10007;
    const ERR_CAN_NOT_TRADE_IMMEDIATELY: u64 = 10008;
    // deposit, withdraw and swap errors
    const ERR_VAULT_ALREADY_HANDLED: u64 = 10009;
    const ERR_SYMBOL_ALREADY_HANDLED: u64 = 10010;
    const ERR_VAULTS_NOT_TOTALLY_HANDLED: u64 = 10011;
    const ERR_SYMBOLS_NOT_TOTALLY_HANDLED: u64 = 10012;
    const ERR_UNEXPECTED_MARKET_VALUE: u64 = 10013;
    const ERR_MISMATCHED_REBASING_FEE_MODEL: u64 = 10014;
    const ERR_SWAPPING_SAME_COINS: u64 = 10015; 
    const ERR_INVALID_OPEN_AMOUNT: u64 = 10016;
    const ERR_INVALID_COLLATERAL: u64 = 10017;
    const ERR_INVALID_DECREASE_AMOUNT: u64 = 10018;
    const ERR_INVALID_FEE: u64 = 10019;
    const ERR_PACKAGE_VERSION_EXPIRED: u64 = 10020;
    const ERR_VERSION_ALREADY_MIGRATED: u64 = 10021;
    const ERR_INVALID_VAULT_WEIGHT: u64 = 10022;
    const ERR_INVALID_HOLDING_DURATION: u64 = 10023;
    const ERR_INVALID_FEE_BPS: u64 = 10024;
    const ERR_INVALID_LEVERAGE: u64 = 10025;
    const ERR_INVALID_LIQUIDATION_THRESHOLD: u64 = 10026;
    const ERR_INVALID_LIQUIDATION_BONUS: u64 = 10027;
    const ERR_INVALID_LIQUIDATION_PARAMS: u64 = 10028;
    const ERR_INVALID_FEE_RATE_PERCENT: u64 = 10029;
    const ERR_INVALID_REFERRAL_RATE: u64 = 10030;
    const ERR_INVALID_FEE_COIN: u64 = 10031;
    const ERR_ORDER_FEE_VALUE_TOO_LESS: u64 = 10032;
    const ERR_EXCEED_MAX_OPENING_SIZE: u64 = 10033;
    const ERR_EXCEED_MAX_OPENING_SIZE_PER_POSITION: u64 = 10034;

    // bit mask for function name
    // Basic Operations
    const FUNC_DEPOSIT: u8 = 1;                    // deposit
    const FUNC_WITHDRAW: u8 = 2;                   // withdraw
    const FUNC_SWAP: u8 = 3;                       // swap
    // Position Operations
    const FUNC_OPEN_POSITION: u8 = 4;              // open_position
    const FUNC_OPEN_POSITION_WITH_SCARD: u8 = 5;   // open_position_with_scard
    const FUNC_DECREASE_POSITION: u8 = 6;          // decrease_position
    const FUNC_DECREASE_POSITION_WITH_SCARD: u8 = 7; // decrease_position_with_scard
    const FUNC_DECREASE_POSITION_RESERVED: u8 = 8;          // decrease_reserved_from_position
    const FUNC_PLEDGE_IN_POSITION: u8 = 9;          // pledge_in_position
    const FUNC_REDEEM_POSITION: u8 = 10;            // redeem_from_position
    const FUNC_LIQUIDATE_POSITION: u8 = 11;        // liquidate_position
    const FUNC_CLEAR_CLOSED_POSITION: u8 = 12;    // clear_closed_position
    // Order Operations
    const FUNC_CLEAR_DECREASE_POSITION_ORDER: u8 = 13; // clear_decrease_position_order
    const FUNC_EXECUTE_DECREASE_POSITION_ORDER: u8 = 14; // execute_decrease_position_order
    const FUNC_EXECUTE_OPEN_POSITION_ORDER: u8 = 15; // execute_open_position_order
    const FUNC_CLEAR_OPEN_POSITION_ORDER: u8 = 16; // clear_open_position_order
    // Valuation Operations
    const FUNC_CREATE_VAULTS_VALUATION: u8 = 17; // create_vaults_valuation
    const FUNC_CREATE_SYMBOLS_VALUATION: u8 = 18; // create_symbols_valuation
    const FUNC_VAULTE_VAULT: u8 = 19; // vaulte_vault
    const FUNC_VAULTE_SYMBOL: u8 = 20; // vaulte_symbol
    // Referral Operations
    const FUNC_ADD_NEW_REFERRAL: u8 = 21; // add_new_referral
    // Admin Order Cleanup Operations
    const FUNC_FORCE_CLEAR_EXECUTED_OPEN_POSITION_ORDER: u8 = 22; // force_clear_executed_open_position_order
    const FUNC_FORCE_CLEAR_EXECUTED_DECREASE_POSITION_ORDER: u8 = 23; // force_clear_executed_decrease_position_order

    // PTB Operations
    const FUNC_DEPOSIT_PTB: u8 = 24;
    const FUNC_WITHDRAW_PTB: u8 = 25;

    // New Position Operations
    const FUNC_DECREASE_POSITION_V1: u8 = 26;   // decrease_position_common_v1

    // Admin Operations
    const FUNC_ADMIN_ADD_LIQUIDITY: u8 = 27;    // admin_add_liquidity_to_vault

    // Constant values
    const MIN_HOLDING_DURATION: u64 = 10;      // 10 seconds

    const WAD: u256 = 1_000_000_000_000_000_000;

    const MAX_VAULT_WEIGHT_RATE: u256 = WAD;  // 100%
    const MIN_VAULT_WEIGHT_RATE: u256 = WAD / 100;      // 1%

    const MAX_FEE_BPS: u256 = 2 * WAD / 100;      // 200 bps
    const MIN_FEE_BPS: u256 = WAD / 10000;          // 1 bp

    const MAX_LEVERAGE_VALUE: u64 = 100;       // 100x
    const MIN_LEVERAGE_VALUE: u64 = 1;         // 1x

    // liquidation_threshold + liquidation_bonus < 100%
    const MAX_LIQUIDATION_THRESHOLD_RATE: u256 = 999 * WAD / 1000;  // 99.9%
    const MIN_LIQUIDATION_THRESHOLD_RATE: u256 = WAD / 100;  // 1%
    const MAX_LIQUIDATION_BONUS_RATE: u256 = 999 * WAD / 1000; // 99.9%
    const MIN_LIQUIDATION_BONUS_RATE: u256 = WAD / 100; // 1%

    // config fee rate percent
    const MAX_CONFIG_FEE_RATE_PERCENT: u256 = 50 * WAD / 100; // 50%
    const MIN_CONFIG_FEE_RATE_PERCENT: u256 = WAD / 100; // 1%

    // referral rate percent
    const MAX_REFERRAL_RATE_PERCENT: u256 = 25 * WAD / 100; // 25%
    const MIN_REFERRAL_RATE_PERCENT: u256 = WAD / 100; // 1%

    // ZLP Decimals
    const ZLP_DECIMALS: u64 = 1_000_000;

    // Rebase Fee Multiplier
    const DEFAULT_REBASE_FEE_MULTIPLIER: u256 = WAD / 100; // 0.01

    //=== dynamic object keys ===
    const FEE_CONFIG_DYNAMIC_KEY: u64 = 10001;

    // === Internal Functions ===

    fun new_function_mask<L>(_: &Market<L>, name: u8): FunctionMask<L> {
        FunctionMask<L> { name }
    }

    fun is_function_disabled<L>(market: &Market<L>, func_mask: FunctionMask<L>): bool {
        vec_set::contains(&market.disabled_functions, &func_mask)
    }

    fun check_version<L>(market: &Market<L>) {
        assert!(market.version == PACKAGE_VERSION, ERR_PACKAGE_VERSION_EXPIRED);
    }

    fun validate_vault_weight(weight: u256) {
        assert!(weight >= MIN_VAULT_WEIGHT_RATE && weight <= MAX_VAULT_WEIGHT_RATE, ERR_INVALID_VAULT_WEIGHT);
    }

    fun validate_holding_duration(duration: u64) {
        assert!(duration >= MIN_HOLDING_DURATION, ERR_INVALID_HOLDING_DURATION);
    }

    fun validate_fee_bps(fee_bps: u256) {
        assert!(fee_bps >= MIN_FEE_BPS && fee_bps <= MAX_FEE_BPS, ERR_INVALID_FEE_BPS);
    }

    fun validate_leverage(leverage: u64) {
        assert!(leverage >= MIN_LEVERAGE_VALUE && leverage <= MAX_LEVERAGE_VALUE, ERR_INVALID_LEVERAGE);
    }

    fun validate_liquidation_params(threshold: u256, bonus: u256) {
        assert!(
            threshold >= MIN_LIQUIDATION_THRESHOLD_RATE && threshold <= MAX_LIQUIDATION_THRESHOLD_RATE,
            ERR_INVALID_LIQUIDATION_THRESHOLD,
        );
        assert!(
            bonus >= MIN_LIQUIDATION_BONUS_RATE && bonus <= MAX_LIQUIDATION_BONUS_RATE,
            ERR_INVALID_LIQUIDATION_BONUS,
        );
        // liquidation_threshold + liquidation_bonus < 100%
        assert!(
            threshold + bonus < WAD,
            ERR_INVALID_LIQUIDATION_PARAMS,
        );
    }

    fun validate_config_fee_rate(fee_rate_percent: u256) {
        assert!(fee_rate_percent >= MIN_CONFIG_FEE_RATE_PERCENT && fee_rate_percent <= MAX_CONFIG_FEE_RATE_PERCENT, ERR_INVALID_FEE_RATE_PERCENT);
    }

    fun validate_referral_rate(referral_rate: u256) {
        assert!(referral_rate >= MIN_REFERRAL_RATE_PERCENT && referral_rate <= MAX_REFERRAL_RATE_PERCENT, ERR_INVALID_REFERRAL_RATE);
    }

    #[lint_allow(self_transfer)]
    fun pay_from_balance<T>(
        balance: Balance<T>,
        receiver: address,
        ctx: &mut TxContext,
    ) {
        if (balance::value(&balance) > 0) {
            transfer::public_transfer(coin::from_balance(balance, ctx), receiver);
        } else {
            balance::destroy_zero(balance);
        }
    }

    fun get_referral_data(
        referrals: &Table<address, Referral>,
        owner: address,
    ): (Rate, address) {
        if (table::contains(referrals, owner)) {
            let referral = table::borrow(referrals, owner);
            (referral::get_rebate_rate(referral), referral::get_referrer(referral))
        } else {
            (rate::zero(), @0x0)
        }
    }

    fun finalize_vaults_valuation<L>(
        market: &mut Market<L>,
        valuation: VaultsValuation,
    ): (VecMap<TypeName, VaultInfo>, Decimal, Decimal) {
        // check market package version
        check_version(market);

        let VaultsValuation {
            timestamp: _,
            num,
            handled,
            total_weight,
            value,
        } = valuation;
        assert!(vec_map::size(&handled) == num, ERR_VAULTS_NOT_TOTALLY_HANDLED);
        // release vaults
        market.vaults_locked = false;

        (handled, total_weight, value)
    }

    fun finalize_symbols_valuation<L>(
        market: &mut Market<L>,
        valuation: SymbolsValuation,
    ): SDecimal {
        // check market package version
        check_version(market);

        let SymbolsValuation {
            timestamp: _,
            num,
            lp_supply_amount: _,
            handled,
            value,
        } = valuation;
        assert!(vec_set::size(&handled) == num, ERR_SYMBOLS_NOT_TOTALLY_HANDLED);
        // release symbols
        market.symbols_locked = false;

        value
    }

    fun finalize_market_valuation<L>(
        market: &mut Market<L>,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
    ): (
        VecMap<TypeName, VaultInfo>,
        Decimal,
        Decimal,
        Decimal,
    ) {
        // check market package version
        check_version(market);

        let (handled_vaults, total_weight, total_vaults_value) =
            finalize_vaults_valuation(market, vaults_valuation);
        let total_symbols_value =
            finalize_symbols_valuation(market, symbols_valuation);

        let market_value = sdecimal::add_with_decimal(
            total_symbols_value,
            total_vaults_value,
        );
        // This should not happen, but we need to check it
        assert!(sdecimal::is_positive(&market_value), ERR_UNEXPECTED_MARKET_VALUE);

        (
            handled_vaults,
            total_weight,
            total_vaults_value,
            sdecimal::value(&market_value),
        )
    }

    // === Public Read Functions ===

    public fun rebase_fee_model<L>(market: &Market<L>): &ID {
        &market.rebase_fee_model
    }
    
    public fun vault<L, C>(market: &Market<L>): &Vault<C> {
        bag::borrow(&market.vaults, VaultName<C> {})
    }
    
    /// Checks if a vault with the specified collateral type exists in the market
    /// @return true if the vault exists, false otherwise
    public fun has_vault<L, C>(market: &Market<L>): bool {
        bag::contains(&market.vaults, VaultName<C> {})
    }
    
    public fun symbol<L, I, D>(market: &Market<L>): &Symbol {
        bag::borrow(&market.symbols, SymbolName<I, D> {})
    }
    
    /// Checks if a symbol with the specified index type and direction exists in the market
    /// @return true if the symbol exists, false otherwise
    public fun has_symbol<L, I, D>(market: &Market<L>): bool {
        bag::contains(&market.symbols, SymbolName<I, D> {})
    }
    
    public fun position<L, C, I, D>(
        market: &Market<L>,
        id: ID,
        owner: address,
    ): &Position<C> {
        bag::borrow(&market.positions, PositionName<C, I, D> { id, owner })
    }
    
    public fun lp_supply_amount<L>(market: &Market<L>): Decimal {
        // LP decimal is 6
        decimal::div_by_u64(
            decimal::from_u64(balance::supply_value(&market.lp_supply)),
            ZLP_DECIMALS,
        )
    }
    
    public fun parse_direction<D>(): bool {
        let direction = type_name::get<D>();
        if (direction == type_name::get<LONG>()) {
            true
        } else {
            assert!(
                direction == type_name::get<SHORT>(),
                ERR_INVALID_DIRECTION,
            );
            false
        }
    }

    public fun validate_market_valuation<L>(
        market: &mut Market<L>,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
    ): (
        VecMap<TypeName, VaultInfo>,
        Decimal,
        Decimal,
        Decimal,
    ) {
        // check market package version
        check_version(market);

        let (handled_vaults, total_weight, total_vaults_value) =
            finalize_vaults_valuation(market, vaults_valuation);
        let total_symbols_value =
            finalize_symbols_valuation(market, symbols_valuation);

        let market_value = sdecimal::add_with_decimal(
            total_symbols_value,
            total_vaults_value,
        );
        // This should not happen, but we need to check it
        assert!(sdecimal::is_positive(&market_value), ERR_UNEXPECTED_MARKET_VALUE);

        (
            handled_vaults,
            total_weight,
            total_vaults_value,
            sdecimal::value(&market_value),
        )
    }

    public fun calculate_market_lp_price<L>(
        market: &mut Market<L>,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
    ): Decimal {
        // check market package version
        check_version(market);

        // Call validate_market_valuation to get market value
        let (_, _, _, market_value) = validate_market_valuation(
            market,
            vaults_valuation,
            symbols_valuation,
        );

        // Get the lp supply amount
        let lp_supply = lp_supply_amount(market);

        // Return the lp token price by dividing market_value by market_supply
        // If supply is zero, return zero to avoid division by zero
        if (decimal::is_zero(&lp_supply)) {
            decimal::zero()
        } else {
            decimal::div(market_value, lp_supply)
        }
    }
    
    // === Public Write Functions ===

    // Basic Operations
    public fun deposit<L, C>(
        market: &mut Market<L>,
        model: &RebaseFeeModel,
        deposit: Coin<C>,
        min_amount_out: u64,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_DEPOSIT)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);
        assert!(
            object::id(model) == market.rebase_fee_model,
            ERR_MISMATCHED_REBASING_FEE_MODEL,
        );

        let minter = tx_context::sender(ctx);
        let (_referral_rate, referrer) = get_referral_data(&market.referrals, minter);
        let deposit_amount = coin::value(&deposit);
        let lp_supply_amount = balance::supply_value(&market.lp_supply);
        let (
            mut handled_vaults,
            total_weight,
            total_vaults_value,
            market_value,
        ) = finalize_market_valuation(market, vaults_valuation, symbols_valuation);
        let (_, VaultInfo { price, value: vault_value }) = vec_map::remove(
            &mut handled_vaults,
            &type_name::get<VaultName<C>>(),
        );

        let vault: &mut Vault<C> = bag::borrow_mut(&mut market.vaults, VaultName<C> {});

        let (mint_amount, fee_value) = pool::deposit(
            vault,
            model,
            &price,
            coin::into_balance(deposit),
            min_amount_out,
            lp_supply_amount,
            market_value,
            vault_value,
            total_vaults_value,
            total_weight,
        );

        // mint to sender
        let minted = balance::increase_supply(&mut market.lp_supply, mint_amount);
        pay_from_balance(minted, minter, ctx);

        // emit deposited
        event::emit(Deposited<C> {
            minter,
            price: agg_price::price_of(&price),
            deposit_amount,
            mint_amount,
            fee_value,
            referrer,
        });
    }

    public fun deposit_ptb<L, C>(
        market: &mut Market<L>,
        model: &RebaseFeeModel,
        deposit: Coin<C>,
        min_amount_out: u64,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
        ctx: &mut TxContext,
    ): Coin<L> {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_DEPOSIT_PTB)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);
        assert!(
            object::id(model) == market.rebase_fee_model,
            ERR_MISMATCHED_REBASING_FEE_MODEL,
        );

        let minter = tx_context::sender(ctx);
        let (_referral_rate, referrer) = get_referral_data(&market.referrals, minter);
        let deposit_amount = coin::value(&deposit);
        let lp_supply_amount = balance::supply_value(&market.lp_supply);
        let (
            mut handled_vaults,
            total_weight,
            total_vaults_value,
            market_value,
        ) = finalize_market_valuation(market, vaults_valuation, symbols_valuation);
        let (_, VaultInfo { price, value: vault_value }) = vec_map::remove(
            &mut handled_vaults,
            &type_name::get<VaultName<C>>(),
        );

        let vault: &mut Vault<C> = bag::borrow_mut(&mut market.vaults, VaultName<C> {});

        let (mint_amount, fee_value) = pool::deposit(
            vault,
            model,
            &price,
            coin::into_balance(deposit),
            min_amount_out,
            lp_supply_amount,
            market_value,
            vault_value,
            total_vaults_value,
            total_weight,
        );

        // mint to sender
        let minted = balance::increase_supply(&mut market.lp_supply, mint_amount);

        // emit deposited
        event::emit(Deposited<C> {
            minter,
            price: agg_price::price_of(&price),
            deposit_amount,
            mint_amount,
            fee_value,
            referrer,
        });

        coin::from_balance(minted, ctx)
    }
    
    public fun withdraw<L, C>(
        market: &mut Market<L>,
        model: &RebaseFeeModel,
        burn: Coin<L>,
        min_amount_out: u64,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_WITHDRAW)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);
        assert!(
            object::id(model) == market.rebase_fee_model,
            ERR_MISMATCHED_REBASING_FEE_MODEL,
        );

        let burner = tx_context::sender(ctx);
        let lp_supply_amount = balance::supply_value(&market.lp_supply);
        let (
            mut handled_vaults,
            total_weight,
            total_vaults_value,
            market_value,
        ) = finalize_market_valuation(market, vaults_valuation, symbols_valuation);
        let (_, VaultInfo { price, value: vault_value }) = vec_map::remove(
            &mut handled_vaults,
            &type_name::get<VaultName<C>>(),
        );

        let vault: &mut Vault<C> = bag::borrow_mut(&mut market.vaults, VaultName<C> {});

        // burn LP
        let burn_amount = balance::decrease_supply(
            &mut market.lp_supply,
            coin::into_balance(burn),
        );

        // withdraw to burner
        let (withdraw, fee_value) = pool::withdraw(
            vault,
            model,
            &price,
            burn_amount,
            min_amount_out,
            lp_supply_amount,
            market_value,
            vault_value,
            total_vaults_value,
            total_weight,
        );

        let withdraw_amount = balance::value(&withdraw);
        pay_from_balance(withdraw, burner, ctx);

        // emit withdrawn
        event::emit(Withdrawn<C> {
            burner,
            price: agg_price::price_of(&price),
            withdraw_amount,
            burn_amount,
            fee_value,
        });
    }

    public fun withdraw_ptb<L, C>(
        market: &mut Market<L>,
        model: &RebaseFeeModel,
        burn: Coin<L>,
        min_amount_out: u64,
        vaults_valuation: VaultsValuation,
        symbols_valuation: SymbolsValuation,
        ctx: &mut TxContext,
    ): Coin<C> {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_WITHDRAW_PTB)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);
        assert!(
            object::id(model) == market.rebase_fee_model,
            ERR_MISMATCHED_REBASING_FEE_MODEL,
        );

        let burner = tx_context::sender(ctx);
        let lp_supply_amount = balance::supply_value(&market.lp_supply);
        let (
            mut handled_vaults,
            total_weight,
            total_vaults_value,
            market_value,
        ) = finalize_market_valuation(market, vaults_valuation, symbols_valuation);
        let (_, VaultInfo { price, value: vault_value }) = vec_map::remove(
            &mut handled_vaults,
            &type_name::get<VaultName<C>>(),
        );

        let vault: &mut Vault<C> = bag::borrow_mut(&mut market.vaults, VaultName<C> {});

        // burn LP
        let burn_amount = balance::decrease_supply(
            &mut market.lp_supply,
            coin::into_balance(burn),
        );

        // withdraw to burner
        let (withdraw, fee_value) = pool::withdraw(
            vault,
            model,
            &price,
            burn_amount,
            min_amount_out,
            lp_supply_amount,
            market_value,
            vault_value,
            total_vaults_value,
            total_weight,
        );

        let withdraw_amount = balance::value(&withdraw);

        // emit withdrawn
        event::emit(Withdrawn<C> {
            burner,
            price: agg_price::price_of(&price),
            withdraw_amount,
            burn_amount,
            fee_value,
        });

        coin::from_balance(withdraw, ctx)
    }
    
    public fun swap<L, S, D>(
        market: &mut Market<L>,
        model: &RebaseFeeModel,
        source: Coin<S>,
        min_amount_out: u64,
        vaults_valuation: VaultsValuation,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_SWAP)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);
        assert!(
            object::id(model) == market.rebase_fee_model,
            ERR_MISMATCHED_REBASING_FEE_MODEL,
        );
        assert!(
            type_name::get<S>() != type_name::get<D>(),
            ERR_SWAPPING_SAME_COINS,
        );

        let swapper = tx_context::sender(ctx);
        let source_amount = coin::value(&source);
        let (
            mut handled_vaults,
            total_weight,
            total_vaults_value,
        ) = finalize_vaults_valuation(market, vaults_valuation);
        let (_, VaultInfo { price: source_price, value: source_vault_value }) =
            vec_map::remove(&mut handled_vaults, &type_name::get<VaultName<S>>());
        let (_, VaultInfo { price: dest_price, value: dest_vault_value }) =
            vec_map::remove(&mut handled_vaults, &type_name::get<VaultName<D>>());

        // swap step 1
        let (swap_value, source_fee_value) = pool::swap_in<S>(
            bag::borrow_mut(&mut market.vaults, VaultName<S> {}),
            model,
            &source_price,
            coin::into_balance(source),
            source_vault_value,
            total_vaults_value,
            total_weight,
        );

        // swap step 2
        let (receiving, dest_fee_value) = pool::swap_out<D>(
            bag::borrow_mut(&mut market.vaults, VaultName<D> {}),
            model,
            &dest_price,
            min_amount_out,
            swap_value,
            dest_vault_value,
            total_vaults_value,
            total_weight,
        );

        let dest_amount = balance::value(&receiving);
        pay_from_balance(receiving, swapper, ctx);

        // emit swapped
        event::emit(Swapped<S, D> {
            swapper,
            source_price: agg_price::price_of(&source_price),
            dest_price: agg_price::price_of(&dest_price),
            source_amount,
            dest_amount,
            fee_value: decimal::add(source_fee_value, dest_fee_value),
        });
    }

    // Position Operations
    fun get_symbol_instant_exit_fee_config<I, D>(
        market_id: &UID,
    ) : PositionInstantExitFeeConfig {
        let symbol_name = SymbolName<I, D> {};
        if (dynamic_object_field::exists_(market_id, symbol_name)) {
            let config: &SymbolConfig = dynamic_object_field::borrow(market_id, symbol_name);
            config.instant_exit_fee_config
        } else {
            // Default config if SymbolConfig doesn't exist
            position::default_position_instant_exit_fee_config()
        }
    }

    #[lint_allow(self_transfer)]
    #[allow(unused_mut_ref)]
    fun open_position_common<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        position_config: &WrappedPositionConfig<I, D>,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        collateral: Coin<C>,
        fee: Coin<F>,
        trade_level: u8,
        open_amount: u64,
        reserve_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        scard_rebate_rate: Option<Rate>,
        scard_id: Option<ID>,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_OPEN_POSITION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        assert!(open_amount > 0, ERR_INVALID_OPEN_AMOUNT);
        assert!(coin::value(&collateral) > 0, ERR_INVALID_COLLATERAL);
        assert!(coin::value(&fee) > 0, ERR_INVALID_FEE);
        // fee coin type has to be the same as collateral
        assert!(type_name::get<C>() == type_name::get<F>(), ERR_INVALID_FEE_COIN);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let owner = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let symbol_name = SymbolName<I, D> {};
        let symbol: &mut Symbol = bag::borrow_mut(&mut market.symbols, symbol_name);
        let (max_opening_size, max_opening_size_enabled, max_opening_size_per_position, max_opening_size_per_position_enabled) = if (dynamic_object_field::exists_(&market.id, symbol_name)) {
            let config: &SymbolConfig = dynamic_object_field::borrow(&market.id, symbol_name);
            (config.max_opening_size, config.max_opening_size_enabled, config.max_opening_size_per_position, config.max_opening_size_per_position_enabled)
        } else {
            (decimal::zero(), false, decimal::zero(), false)
        };
        
        let collateral_price_threshold = decimal::from_raw(collateral_price_threshold);
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );
        let limited_index_price = decimal::from_raw(limited_index_price);
        let (referral_rate, referrer) = get_referral_data(&market.referrals, owner);

        // check max opening size
        if (max_opening_size_enabled && decimal::gt(&max_opening_size, &decimal::zero())) {
            let open_size = agg_price::coins_to_value(
                &index_price,
                open_amount,
            );
            assert!(
                decimal::le(&decimal::add(pool::symbol_opening_size(symbol), open_size), &max_opening_size),
                ERR_EXCEED_MAX_OPENING_SIZE,
            );
        };

        // check max opening size per position
        if (max_opening_size_per_position_enabled && decimal::gt(&max_opening_size_per_position, &decimal::zero())) {
            let open_size = agg_price::coins_to_value(
                &index_price,
                open_amount,
            );
            assert!(
                decimal::le(&open_size, &max_opening_size_per_position),
                ERR_EXCEED_MAX_OPENING_SIZE_PER_POSITION,
            );
        };

        // check if limited order can be placed
        let placed = if (long) {
            decimal::gt(&agg_price::price_of(&index_price), &limited_index_price)
        } else {
            decimal::lt(&agg_price::price_of(&index_price), &limited_index_price)
        };

        if (placed) {
            assert!(trade_level < 2, ERR_CAN_NOT_CREATE_ORDER);
            let vault: &mut Vault<C> = bag::borrow_mut(
                &mut market.vaults,
                VaultName<C> {},
            );

            let collateral_price = agg_price::parse_pyth_feeder(
                pool::vault_price_config(vault),
                collateral_feeder,
                timestamp,
            );
            let fee_balance = coin::into_balance(fee);
            // compute order fee value with collateral price
            let order_fee_value = agg_price::coins_to_value(
                &collateral_price,
                balance::value(&fee_balance),
            );
            let min_order_fee_value = position::config_min_order_fee_value(&position_config.inner);
            assert!(decimal::ge(&order_fee_value, &min_order_fee_value), ERR_ORDER_FEE_VALUE_TOO_LESS);

            let order_id = object::new(ctx);
            let order_name = OrderName<C, I, D, F> {
                id: object::uid_to_inner(&order_id),
                owner,
                position_id: option::none(),
            };
            let (order, event) = orders::new_open_position_order(
                timestamp,
                open_amount,
                reserve_amount,
                limited_index_price,
                collateral_price_threshold,
                position_config.inner,
                coin::into_balance(collateral),
                fee_balance,
                scard_id,
                scard_rebate_rate,
                referrer,
            );

            bag::add(&mut market.orders, order_name, order);

            transfer::transfer(
                OrderCap<C, I, D, F> {
                    id: order_id,
                    position_id: order_name.position_id,
                },
                owner,
            );

            // emit order created
            event::emit(OrderCreated { order_name, event });
        } else {
            assert!(trade_level > 0, ERR_CAN_NOT_TRADE_IMMEDIATELY);

            let vault: &mut Vault<C> = bag::borrow_mut(
                &mut market.vaults,
                VaultName<C> {},
            );

            let collateral_price = agg_price::parse_pyth_feeder(
                pool::vault_price_config(vault),
                collateral_feeder,
                timestamp,
            );

            let fee_config: &FeeConfig = dynamic_object_field::borrow(&market.id, FEE_CONFIG_DYNAMIC_KEY);
            
            let position_id = object::new(ctx);
            let position_name = PositionName<C, I, D> {
                id: object::uid_to_inner(&position_id),
                owner,
            };
            
            let mut collateral = coin::into_balance(collateral);
            let result = pool::open_position(
                vault,
                symbol,
                fee_config,
                reserving_fee_model,
                funding_fee_model,
                &position_config.inner,
                &collateral_price,
                &index_price,
                &mut collateral,
                collateral_price_threshold,
                referral_rate,
                scard_rebate_rate,
                long,
                open_amount,
                reserve_amount,
                lp_supply_amount,
                timestamp,
                referrer,
            );
            balance::destroy_zero(collateral);

            let (position, referral_rebate, fee_rebate, scard_fee_rebate, event) =
                pool::unwrap_open_position_result(result);

            bag::add(&mut market.positions, position_name, position);

            transfer::transfer(
                PositionCap<C, I, D> { id: position_id },
                owner,
            );
            pay_from_balance(referral_rebate, referrer, ctx);
            let fee_collector = fee::get_fee_collector(fee_config);
            pay_from_balance(fee_rebate, fee_collector, ctx);

            if (option::is_some(&scard_fee_rebate)) {
                if (option::is_some(&scard_id)) {
                    let id = *option::borrow(&scard_id);
                    pay_from_balance(
                        option::destroy_some(scard_fee_rebate),
                        object::id_to_address(&id),
                        ctx
                    );
                } else {
                    // Instead of just destroying the value, we need to handle it properly
                    // Pay it to the fee collector as a fallback
                    pay_from_balance(
                        option::destroy_some(scard_fee_rebate),
                        fee_collector,
                        ctx
                    );
                };
            } else {
                option::destroy_none(scard_fee_rebate);
            };
            transfer::public_transfer(fee, owner);

            // emit position opened
            event::emit(PositionClaimed {
                position_name: option::some(position_name),
                event,
            });
        }
    }

    public entry fun open_position<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        position_config: &WrappedPositionConfig<I, D>,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        collateral: Coin<C>,
        fee: Coin<F>,
        trade_level: u8, // 0: not, 1: allowed, 2: must
        open_amount: u64,
        reserve_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_OPEN_POSITION)), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        
        open_position_common(
            clock, market, reserving_fee_model, funding_fee_model,
            position_config, collateral_feeder, index_feeder,
            collateral, fee, trade_level, open_amount, reserve_amount,
            collateral_price_threshold, limited_index_price,
            option::none(), // no scard rebate
            option::none(), // no scard id
            ctx
        )
    }

    public entry fun open_position_with_scard<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        position_config: &WrappedPositionConfig<I, D>,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        collateral: Coin<C>,
        fee: Coin<F>,
        trade_level: u8, // 0: not, 1: allowed, 2: must
        open_amount: u64,
        reserve_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        sudo_card: &SudoCard,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_OPEN_POSITION_WITH_SCARD)), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        assert!(open_amount > 0, ERR_INVALID_OPEN_AMOUNT);
        assert!(coin::value(&collateral) > 0, ERR_INVALID_COLLATERAL);
        assert!(coin::value(&fee) > 0, ERR_INVALID_FEE);

        let scard_rebate_rate = scard::calculate_card_rebate_rate(sudo_card);
        open_position_common(
            clock, market, reserving_fee_model, funding_fee_model,
            position_config, collateral_feeder, index_feeder,
            collateral, fee, trade_level, open_amount, reserve_amount,
            collateral_price_threshold, limited_index_price,
            option::some(scard_rebate_rate),
            option::some(object::id(sudo_card)),
            ctx
        )
    }

    #[lint_allow(self_transfer)]
    #[allow(unused_mut_ref)]
    fun decrease_position_common<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        fee: Coin<F>,
        trade_level: u8, // 0: not, 1: allowed, 2: must
        take_profit: bool,
        decrease_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        scard_rebate_rate: Option<Rate>,
        scard_id: Option<ID>,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_DECREASE_POSITION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        assert!(decrease_amount > 0, ERR_INVALID_DECREASE_AMOUNT);
        assert!(coin::value(&fee) > 0, ERR_INVALID_FEE);
        assert!(type_name::get<C>() == type_name::get<F>(), ERR_INVALID_FEE_COIN);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let owner = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let symbol: &mut Symbol = bag::borrow_mut(&mut market.symbols, SymbolName<I, D> {});
        let position_name = PositionName<C, I, D> {
            id: object::uid_to_inner(&position_cap.id),
            owner,
        };

        let collateral_price_threshold = decimal::from_raw(collateral_price_threshold);
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );
        let limited_index_price = decimal::from_raw(limited_index_price);
        let (referral_rate, referrer) = get_referral_data(&market.referrals, owner);

        // check if limit order can be placed
        let placed = if (long) {
            decimal::lt(&agg_price::price_of(&index_price), &limited_index_price)
        } else {
            decimal::gt(&agg_price::price_of(&index_price), &limited_index_price)
        };

        // Decrease order is allowed to create:
        // 1: limit order can be placed
        // 2: limit order can not placed, but it must be a stop loss order
        if (placed || !take_profit) {
            assert!(trade_level < 2, ERR_CAN_NOT_CREATE_ORDER);
            let vault: &mut Vault<C> = bag::borrow_mut(
                &mut market.vaults,
                VaultName<C> {},
            );
            let collateral_price = agg_price::parse_pyth_feeder(
                pool::vault_price_config(vault),
                collateral_feeder,
                timestamp,
            );
            let fee_balance = coin::into_balance(fee);
            // compute order fee value with collateral price
            let order_fee_value = agg_price::coins_to_value(
                &collateral_price,
                balance::value(&fee_balance),
            );
            // Need to access the position to get its config
            let position: &mut Position<C> = bag::borrow_mut(
                &mut market.positions,
                position_name,
            );

            let min_order_fee_value = position::config_min_order_fee_value(position::position_config(position));
            assert!(decimal::ge(&order_fee_value, &min_order_fee_value), ERR_ORDER_FEE_VALUE_TOO_LESS);

            let order_id = object::new(ctx);
            let order_name = OrderName<C, I, D, F> {
                id: object::uid_to_inner(&order_id),
                owner,
                position_id: option::some(position_name.id),
            };
            let (order, event) = orders::new_decrease_position_order(
                timestamp,
                take_profit,
                decrease_amount,
                limited_index_price,
                collateral_price_threshold,
                fee_balance,
                scard_id,
                scard_rebate_rate,
                referrer,
            );

            bag::add(&mut market.orders, order_name, order);

            transfer::transfer(
                OrderCap<C, I, D, F> {
                    id: order_id,
                    position_id: order_name.position_id,
                },
                owner,
            );

            // emit order created
            event::emit(OrderCreated { order_name, event });
        } else {
            assert!(trade_level > 0, ERR_CAN_NOT_TRADE_IMMEDIATELY);

            let vault: &mut Vault<C> = bag::borrow_mut(
                &mut market.vaults,
                VaultName<C> {},
            );
            let position: &mut Position<C> = bag::borrow_mut(
                &mut market.positions,
                position_name,
            );

            let collateral_price = agg_price::parse_pyth_feeder(
                pool::vault_price_config(vault),
                collateral_feeder,
                timestamp,
            );

            let fee_config: &FeeConfig = dynamic_object_field::borrow(&market.id, FEE_CONFIG_DYNAMIC_KEY);
            let result = pool::decrease_position(
                vault,
                symbol,
                fee_config,
                position,
                reserving_fee_model,
                funding_fee_model,
                &collateral_price,
                &index_price,
                collateral_price_threshold,
                referral_rate,
                scard_rebate_rate,
                long,
                decrease_amount,
                lp_supply_amount,
                timestamp,
                referrer,
            );

            let (to_trader, referral_rebate, fee_rebate, scard_fee_rebate, event) =
                pool::unwrap_decrease_position_result(result);

            pay_from_balance(to_trader, owner, ctx);
            pay_from_balance(referral_rebate, referrer, ctx);
            let fee_collector = fee::get_fee_collector(fee_config);
            pay_from_balance(fee_rebate, fee_collector, ctx);

            if (option::is_some(&scard_fee_rebate)) {
                if (option::is_some(&scard_id)) {
                    let id = *option::borrow(&scard_id);
                    pay_from_balance(
                        option::destroy_some(scard_fee_rebate),
                        object::id_to_address(&id),
                        ctx
                    );
                } else {
                    // Instead of just destroying the value, we need to handle it properly
                    // Pay it to the fee collector as a fallback
                    pay_from_balance(
                        option::destroy_some(scard_fee_rebate),
                        fee_collector,
                        ctx
                    );
                };
            } else {
                option::destroy_none(scard_fee_rebate);
            };

            transfer::public_transfer(fee, owner);

            // emit decrease position
            event::emit(PositionClaimed {
                position_name: option::some(position_name),
                event,
            });
        }
    }

    #[lint_allow(self_transfer)]
    #[allow(unused_mut_ref)] 
    fun decrease_position_common_v1<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        fee: Coin<F>,
        trade_level: u8, // 0: not, 1: allowed, 2: must
        take_profit: bool,
        decrease_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        scard_rebate_rate: Option<Rate>,
        scard_id: Option<ID>,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_DECREASE_POSITION_V1),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        assert!(decrease_amount > 0, ERR_INVALID_DECREASE_AMOUNT);
        assert!(coin::value(&fee) > 0, ERR_INVALID_FEE);
        assert!(type_name::get<C>() == type_name::get<F>(), ERR_INVALID_FEE_COIN);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let owner = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let symbol: &mut Symbol = bag::borrow_mut(&mut market.symbols, SymbolName<I, D> {});
        let position_name = PositionName<C, I, D> {
            id: object::uid_to_inner(&position_cap.id),
            owner,
        };

        let collateral_price_threshold = decimal::from_raw(collateral_price_threshold);
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );
        let limited_index_price = decimal::from_raw(limited_index_price);
        let (referral_rate, referrer) = get_referral_data(&market.referrals, owner);

        // check if limit order can be placed
        let placed = if (long) {
            decimal::lt(&agg_price::price_of(&index_price), &limited_index_price)
        } else {
            decimal::gt(&agg_price::price_of(&index_price), &limited_index_price)
        };

        // Decrease order is allowed to create:
        // 1: limit order can be placed
        // 2: limit order can not placed, but it must be a stop loss order
        if (placed || !take_profit) {
            assert!(trade_level < 2, ERR_CAN_NOT_CREATE_ORDER);
            let vault: &mut Vault<C> = bag::borrow_mut(
                &mut market.vaults,
                VaultName<C> {},
            );
            let collateral_price = agg_price::parse_pyth_feeder(
                pool::vault_price_config(vault),
                collateral_feeder,
                timestamp,
            );
            let fee_balance = coin::into_balance(fee);
            // compute order fee value with collateral price
            let order_fee_value = agg_price::coins_to_value(
                &collateral_price,
                balance::value(&fee_balance),
            );
            // Need to access the position to get its config
            let position: &mut Position<C> = bag::borrow_mut(
                &mut market.positions,
                position_name,
            );

            let min_order_fee_value = position::config_min_order_fee_value(position::position_config(position));
            assert!(decimal::ge(&order_fee_value, &min_order_fee_value), ERR_ORDER_FEE_VALUE_TOO_LESS);

            let order_id = object::new(ctx);
            let order_name = OrderName<C, I, D, F> {
                id: object::uid_to_inner(&order_id),
                owner,
                position_id: option::some(position_name.id),
            };
            let (order, event) = orders::new_decrease_position_order(
                timestamp,
                take_profit,
                decrease_amount,
                limited_index_price,
                collateral_price_threshold,
                fee_balance,
                scard_id,
                scard_rebate_rate,
                referrer,
            );

            bag::add(&mut market.orders, order_name, order);

            transfer::transfer(
                OrderCap<C, I, D, F> {
                    id: order_id,
                    position_id: order_name.position_id,
                },
                owner,
            );

            // emit order created
            event::emit(OrderCreated { order_name, event });
        } else {
            assert!(trade_level > 0, ERR_CAN_NOT_TRADE_IMMEDIATELY);

            let vault: &mut Vault<C> = bag::borrow_mut(
                &mut market.vaults,
                VaultName<C> {},
            );
            let position: &mut Position<C> = bag::borrow_mut(
                &mut market.positions,
                position_name,
            );

            let collateral_price = agg_price::parse_pyth_feeder(
                pool::vault_price_config(vault),
                collateral_feeder,
                timestamp,
            );

            let fee_config: &FeeConfig = dynamic_object_field::borrow(&market.id, FEE_CONFIG_DYNAMIC_KEY);
            let instant_exit_fee_config = get_symbol_instant_exit_fee_config<I, D>(&market.id);
            let result = pool::decrease_position_v1(
                vault,
                symbol,
                fee_config,
                position,
                reserving_fee_model,
                funding_fee_model,
                &collateral_price,
                &index_price,
                collateral_price_threshold,
                referral_rate,
                scard_rebate_rate,
                long,
                decrease_amount,
                lp_supply_amount,
                &instant_exit_fee_config,
                timestamp,
                referrer,
            );
            
            let (to_trader, referral_rebate, fee_rebate, scard_fee_rebate, event) =
                pool::unwrap_decrease_position_result_v1(result);

            pay_from_balance(to_trader, owner, ctx);
            pay_from_balance(referral_rebate, referrer, ctx);
            let fee_collector = fee::get_fee_collector(fee_config);
            pay_from_balance(fee_rebate, fee_collector, ctx);

            if (option::is_some(&scard_fee_rebate)) {
                if (option::is_some(&scard_id)) {
                    let id = *option::borrow(&scard_id);
                    pay_from_balance(
                        option::destroy_some(scard_fee_rebate),
                        object::id_to_address(&id),
                        ctx
                    );
                } else {
                    // Instead of just destroying the value, we need to handle it properly
                    // Pay it to the fee collector as a fallback
                    pay_from_balance(
                        option::destroy_some(scard_fee_rebate),
                        fee_collector,
                        ctx
                    );
                };
            } else {
                option::destroy_none(scard_fee_rebate);
            };

            transfer::public_transfer(fee, owner);

            // emit decrease position
            event::emit(PositionClaimed {
                position_name: option::some(position_name),
                event,
            });
        }
    }

    public entry fun decrease_position<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        fee: Coin<F>,
        trade_level: u8, // 0: not, 1: allowed, 2: must
        take_profit: bool,
        decrease_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_DECREASE_POSITION)), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);
        
        decrease_position_common_v1(
            clock, market, position_cap, reserving_fee_model, funding_fee_model,
            collateral_feeder, index_feeder, fee, trade_level, take_profit,
            decrease_amount, collateral_price_threshold, limited_index_price,
            option::none(),
            option::none(),
            ctx
        )
    }

    public entry fun decrease_position_with_scard<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        fee: Coin<F>,
        trade_level: u8,
        take_profit: bool,
        decrease_amount: u64,
        collateral_price_threshold: u256,
        limited_index_price: u256,
        sudo_card: &SudoCard,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_DECREASE_POSITION_WITH_SCARD)), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        assert!(decrease_amount > 0, ERR_INVALID_DECREASE_AMOUNT);
        assert!(coin::value(&fee) > 0, ERR_INVALID_FEE);

        let scard_rebate_rate = scard::calculate_card_rebate_rate(sudo_card);
        decrease_position_common_v1(
            clock, market, position_cap, reserving_fee_model, funding_fee_model,
            collateral_feeder, index_feeder, fee, trade_level, take_profit,
            decrease_amount, collateral_price_threshold, limited_index_price,
            option::some(scard_rebate_rate),
            option::some(object::id(sudo_card)),
            ctx
        )
    }

    public entry fun decrease_reserved_from_position<L, C, I, D>(
        clock: &Clock,
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        reserving_fee_model: &ReservingFeeModel,
        decrease_amount: u64,
        _ctx: &TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_DECREASE_POSITION_RESERVED),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(decrease_amount > 0, ERR_INVALID_DECREASE_AMOUNT);
        assert!(!market.vaults_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let owner = tx_context::sender(_ctx);

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );

        let position_name = PositionName<C, I, D> {
            id: object::uid_to_inner(&position_cap.id),
            owner,
        };
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );

        let event = pool::decrease_reserved_from_position(
            vault,
            position,
            reserving_fee_model,
            decrease_amount,
            timestamp,
        );

        // emit decrease reserved from position
        event::emit(PositionClaimed {
            position_name: option::some(position_name),
            event,
        });
    }
    
    public entry fun pledge_in_position<L, C, I, D>(
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        pledge: Coin<C>,
        _ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_PLEDGE_IN_POSITION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let owner = tx_context::sender(_ctx);

        let position_name = PositionName<C, I, D> {
            id: object::uid_to_inner(&position_cap.id),
            owner,
        };
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );

        let event = pool::pledge_in_position(position, coin::into_balance(pledge));

        // emit pledge in position
        event::emit(PositionClaimed {
            position_name: option::some(position_name),
            event,
        });
    }
    
    public entry fun redeem_from_position<L, C, I, D>(
        clock: &Clock,
        market: &mut Market<L>,
        position_cap: &PositionCap<C, I, D>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        redeem_amount: u64,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_REDEEM_POSITION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let owner = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        let position_name = PositionName<C, I, D> {
            id: object::uid_to_inner(&position_cap.id),
            owner,
        };
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );

        let collateral_price = agg_price::parse_pyth_feeder(
            pool::vault_price_config(vault),
            collateral_feeder,
            timestamp,
        );
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );

        let (redeem, event) = pool::redeem_from_position(
            vault,
            symbol,
            position,
            reserving_fee_model,
            funding_fee_model,
            &collateral_price,
            &index_price,
            long,
            redeem_amount,
            lp_supply_amount,
            timestamp,
        );

        pay_from_balance(redeem, owner, ctx);

        // emit redeem from position
        event::emit(PositionClaimed {
            position_name: option::some(position_name),
            event,
        });
    }
    
    public entry fun liquidate_position<L, C, I, D>(
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        owner: address,
        position_id: address,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_LIQUIDATE_POSITION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let liquidator = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        let position_name = PositionName<C, I, D> {
            id: object::id_from_address(position_id),
            owner,
        };
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );

        let collateral_price = agg_price::parse_pyth_feeder(
            pool::vault_price_config(vault),
            collateral_feeder,
            timestamp,
        );
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );

        let (liquidation_fee, event) = pool::liquidate_position(
            vault,
            symbol,
            position,
            reserving_fee_model,
            funding_fee_model,
            &collateral_price,
            &index_price,
            long,
            lp_supply_amount,
            timestamp,
            liquidator,
        );

        pay_from_balance(liquidation_fee, liquidator, ctx);

        // emit liquidate position
        event::emit(PositionClaimed {
            position_name: option::some(position_name),
            event,
        });
    }
    
    public entry fun clear_closed_position<L, C, I, D>(
        market: &mut Market<L>,
        position_cap: PositionCap<C, I, D>,
        ctx: &TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_CLEAR_CLOSED_POSITION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let PositionCap { id } = position_cap;

        let position_name = PositionName<C, I, D> {
            owner: tx_context::sender(ctx),
            id: object::uid_to_inner(&id),
        };
        if (bag::contains(&market.positions, position_name)) {
            let position: Position<C> = bag::remove(&mut market.positions, position_name);
            position::destroy_position(position);
        };

        object::delete(id);
    }

    // Order Operations
    public entry fun execute_open_position_order<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        owner: address,
        order_id: address,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_EXECUTE_OPEN_POSITION_ORDER),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let executor = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let order_name = OrderName<C, I, D, F> {
            id: object::id_from_address(order_id),
            owner,
            position_id: option::none(),
        };
        let order: &mut OpenPositionOrder<C, F> = bag::borrow_mut(
            &mut market.orders,
            order_name,
        );

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        let collateral_price = agg_price::parse_pyth_feeder(
            pool::vault_price_config(vault),
            collateral_feeder,
            timestamp,
        );
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );

        let fee_config: &FeeConfig = dynamic_object_field::borrow(&market.id, FEE_CONFIG_DYNAMIC_KEY);
        let (referral_rate, referrer) = get_referral_data(&market.referrals, owner);
        let (result, fee) = orders::execute_open_position_order(
            order,
            vault,
            symbol,
            fee_config,
            reserving_fee_model,
            funding_fee_model,
            &collateral_price,
            &index_price,
            referral_rate,
            long,
            lp_supply_amount,
            timestamp,
        );

        let (position, referral_rebate, fee_rebate, scard_fee_rebate, event) =
            pool::unwrap_open_position_result(result);

        let position_id = object::new(ctx);
        let position_name = PositionName<C, I, D> {
            id: object::uid_to_inner(&position_id),
            owner,
        };

        bag::add(&mut market.positions, position_name, position);

        transfer::transfer(
            PositionCap<C, I, D> { id: position_id },
            owner,
        );

        let fee_collector = fee::get_fee_collector(fee_config);
        pay_from_balance(referral_rebate, referrer, ctx);
        pay_from_balance(fee_rebate, fee_collector, ctx);

        if (option::is_some(&scard_fee_rebate)) {
            if (option::is_some(orders::get_scard_id_from_open_order(order)))  {
                let scard_id = *option::borrow(orders::get_scard_id_from_open_order(order));
                pay_from_balance(
                    option::destroy_some(scard_fee_rebate),
                    object::id_to_address(&scard_id),
                    ctx
                );
            } else {
                // Instead of just destroying the value, we need to handle it properly
                // Pay it to the fee collector as a fallback
                pay_from_balance(
                    option::destroy_some(scard_fee_rebate),
                    fee_collector,
                    ctx
                );
            };
        } else {
            option::destroy_none(scard_fee_rebate);
        };

        // emit order executed and open opened
        event::emit(OrderExecuted {
            executor,
            order_name,
            claim: PositionClaimed {
                position_name: option::some(position_name),
                event,
            },
        });

        pay_from_balance(fee, executor, ctx);
    }
    
    public entry fun execute_decrease_position_order<L, C, I, D, F>(
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        owner: address,
        order_id: address,
        position_id: address,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_EXECUTE_DECREASE_POSITION_ORDER),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let executor = tx_context::sender(ctx);
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let position_name = PositionName<C, I, D> {
            id: object::id_from_address(position_id),
            owner,
        };
        let order_name = OrderName<C, I, D, F> {
            id: object::id_from_address(order_id),
            owner,
            position_id: option::some(position_name.id),
        };
        let order: &mut DecreasePositionOrder<F> = bag::borrow_mut(
            &mut market.orders,
            order_name,
        );

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );

        let collateral_price = agg_price::parse_pyth_feeder(
            pool::vault_price_config(vault),
            collateral_feeder,
            timestamp,
        );
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );

        let fee_config: &FeeConfig = dynamic_object_field::borrow(&market.id, FEE_CONFIG_DYNAMIC_KEY);
        let (referral_rate, referrer) = get_referral_data(&market.referrals, owner);
        let instant_exit_fee_config = get_symbol_instant_exit_fee_config<I, D>(&market.id);
        let (result, fee) = orders::execute_decrease_position_order_v1(
            order,
            vault,
            symbol,
            fee_config,
            position,
            reserving_fee_model,
            funding_fee_model,
            &collateral_price,
            &index_price,
            referral_rate,
            long,
            lp_supply_amount,
            &instant_exit_fee_config,
            timestamp,
        );

        let (to_trader, referral_rebate, fee_rebate, scard_fee_rebate, event) =
            pool::unwrap_decrease_position_result_v1(result);

        let fee_collector = fee::get_fee_collector(fee_config);
        pay_from_balance(to_trader, owner, ctx);
        pay_from_balance(referral_rebate, referrer, ctx);
        pay_from_balance(fee_rebate, fee_collector, ctx);
        if (option::is_some(&scard_fee_rebate)) {
            if (option::is_some(orders::get_scard_id_from_decrease_order(order))) {
                let scard_id = *option::borrow(orders::get_scard_id_from_decrease_order(order));
                pay_from_balance(
                    option::destroy_some(scard_fee_rebate),
                    object::id_to_address(&scard_id),
                    ctx
                );
            } else {
                // Instead of just destroying the value, we need to handle it properly
                // Pay it to the fee collector as a fallback
                pay_from_balance(
                    option::destroy_some(scard_fee_rebate),
                    fee_collector,
                    ctx
                );
            };
        } else {
            option::destroy_none(scard_fee_rebate);
        };

        // emit order executed and position decreased
        event::emit(OrderExecuted {
            executor,
            order_name,
            claim: PositionClaimed {
                position_name: option::some(position_name),
                event,
            },
        });
        pay_from_balance(fee, executor, ctx);
    }
    
    public entry fun clear_open_position_order<L, C, I, D, F>(
        market: &mut Market<L>,
        order_cap: OrderCap<C, I, D, F>,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_CLEAR_OPEN_POSITION_ORDER),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let owner = tx_context::sender(ctx);

        let OrderCap { id, position_id } = order_cap;

        let order_name = OrderName<C, I, D, F> {
            id: object::uid_to_inner(&id),
            owner,
            position_id,
        };
        let order: OpenPositionOrder<C, F> = bag::remove(&mut market.orders, order_name);
        let (collateral, fee) = orders::destroy_open_position_order(order);

        object::delete(id);

        // emit order cleared
        event::emit(OrderCleared { order_name });

        pay_from_balance(collateral, owner, ctx);
        pay_from_balance(fee, owner, ctx);
    }
    
    public entry fun clear_decrease_position_order<L, C, I, D, F>(
        market: &mut Market<L>,
        order_cap: OrderCap<C, I, D, F>,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_CLEAR_DECREASE_POSITION_ORDER),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let owner = tx_context::sender(ctx);

        let OrderCap { id, position_id } = order_cap;

        let order_name = OrderName<C, I, D, F> {
            id: object::uid_to_inner(&id),
            owner,
            position_id,
        };
        let order: DecreasePositionOrder<F> = bag::remove(&mut market.orders, order_name);
        let fee = orders::destroy_decrease_position_order(order);

        object::delete(id);

        // emit order cleared
        event::emit(OrderCleared { order_name });

        pay_from_balance(fee, owner, ctx);
    }

    // Valuation Operations
    public fun create_vaults_valuation<L>(
        clock: &Clock,
        market: &mut Market<L>,
    ): VaultsValuation {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_CREATE_VAULTS_VALUATION)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);
        assert!(!market.vaults_locked, ERR_MARKET_ALREADY_LOCKED);
        // lock to avoid re-valuation
        market.vaults_locked = true;

        VaultsValuation {
            timestamp: clock::timestamp_ms(clock) / 1000,
            num: bag::length(&market.vaults),
            handled: vec_map::empty(),
            total_weight: decimal::zero(),
            value: decimal::zero(),
        }
    }
    
    public fun create_symbols_valuation<L>(
        clock: &Clock,
        market: &mut Market<L>,
    ): SymbolsValuation {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_CREATE_SYMBOLS_VALUATION),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        assert!(!market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        // lock to avoid re-valuation
        market.symbols_locked = true;

        SymbolsValuation {
            timestamp: clock::timestamp_ms(clock) / 1000,
            num: bag::length(&market.symbols),
            lp_supply_amount: lp_supply_amount(market),
            handled: vec_set::empty(),
            value: sdecimal::zero(),
        }
    }
    
    public fun valuate_vault<L, C>(
        market: &mut Market<L>,
        model: &ReservingFeeModel,
        feeder: &PythFeeder,
        vaults_valuation: &mut VaultsValuation,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_VAULTE_VAULT),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let timestamp = vaults_valuation.timestamp;
        let vault: &mut Vault<C> = bag::borrow_mut(&mut market.vaults, VaultName<C> {});
        let vault_name = type_name::get<VaultName<C>>();
        assert!(
            !vec_map::contains(&vaults_valuation.handled, &vault_name),
            ERR_VAULT_ALREADY_HANDLED,
        );

        let price = agg_price::parse_pyth_feeder(
            pool::vault_price_config(vault),
            feeder,
            timestamp,
        );
        let value = pool::valuate_vault(vault, model, &price, timestamp);
        vaults_valuation.value = decimal::add(vaults_valuation.value, value);
        vaults_valuation.total_weight = decimal::add(
            vaults_valuation.total_weight,
            pool::vault_weight(vault),
        );

        // update handled vault
        vec_map::insert(
            &mut vaults_valuation.handled,
            vault_name,
            VaultInfo { price, value },
        );
    }
    
    public fun valuate_symbol<L, I, D>(
        market: &mut Market<L>,
        funding_fee_model: &FundingFeeModel,
        feeder: &PythFeeder,
        valuation: &mut SymbolsValuation,
    ) {
        assert!(!is_function_disabled(market, new_function_mask(market, FUNC_VAULTE_SYMBOL)), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let timestamp = valuation.timestamp;
        let long = parse_direction<D>();

        let symbol: &mut Symbol = bag::borrow_mut(&mut market.symbols, SymbolName<I, D> {});
        let symbol_name = type_name::get<SymbolName<I, D>>();
        assert!(
            !vec_set::contains(&valuation.handled, &symbol_name),
            ERR_SYMBOL_ALREADY_HANDLED,
        );

        let price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            feeder,
            timestamp,
        );
        valuation.value = sdecimal::add(
            valuation.value,
            pool::valuate_symbol(
                symbol,
                funding_fee_model,
                &price,
                long,
                valuation.lp_supply_amount,
                timestamp,
            ),
        );

        // update handled symbol
        vec_set::insert(&mut valuation.handled, symbol_name);
    }

    // Referral Operations
    entry fun add_new_referral<L>(
        market: &mut Market<L>,
        referrer: address,
        ctx: &TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_ADD_NEW_REFERRAL),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let owner = tx_context::sender(ctx);
        assert!(
            !table::contains(&market.referrals, owner),
            ERR_ALREADY_HAS_REFERRAL,
        );

        let referral = referral::new_referral(referrer, market.referral_rate);
        table::add(&mut market.referrals, owner, referral);

        // emit referral added
        event::emit(ReferralAdded {
            owner,
            referrer,
            referral_rate: market.referral_rate,
        });
    }

    // === Admin Functions ===
    
    // Market Admin
    public(package) fun create_market<L>(
        lp_supply: Supply<L>,
        referral_rate: Rate,
        ctx: &mut TxContext,
    ) {
        // create rebase fee model
        let model_id = model::create_rebase_fee_model(
            rate::from_permyriad(1), // 0.01 %
            decimal::from_raw(DEFAULT_REBASE_FEE_MULTIPLIER), // 0.01
            ctx,
        );

        let market = Market {
            id: object::new(ctx),
            disabled_functions: vec_set::empty(),
            vaults_locked: false,
            symbols_locked: false,
            referral_rate,
            rebase_fee_model: model_id,
            referrals: table::new(ctx),
            vaults: bag::new(ctx),
            symbols: bag::new(ctx),
            positions: bag::new(ctx),
            orders: bag::new(ctx),
            lp_supply,
            version: PACKAGE_VERSION,
        };
        // emit market created
        event::emit(MarketCreated {
            referrals_parent: object::id(&market.referrals),
            vaults_parent: object::id(&market.vaults),
            symbols_parent: object::id(&market.symbols),
            positions_parent: object::id(&market.positions),
            orders_parent: object::id(&market.orders),
            version: market.version,
        });

        transfer::share_object(market);
    }

    entry fun set_function_status<L>(
        _a: &AdminCap,
        market: &mut Market<L>,
        func_name: u8,
        enabled: bool,
    ) {
        // check package version
        check_version(market);

        let func_mask = new_function_mask(market, func_name);
        if (enabled) {
            if (vec_set::contains(&market.disabled_functions, &func_mask)) {
                vec_set::remove(&mut market.disabled_functions, &func_mask);
            }
        } else {
            if (!vec_set::contains(&market.disabled_functions, &func_mask)) {
                vec_set::insert(&mut market.disabled_functions, func_mask);
            }
        };
        event::emit(FunctionStatusUpdated { func_name, enabled });
    }

    // Migrate Package Version
    entry fun migrate_version<L>(
        _: &AdminCap,
        market: &mut Market<L>,
    ) {
        assert!(market.version < PACKAGE_VERSION, ERR_VERSION_ALREADY_MIGRATED);
        market.version = PACKAGE_VERSION;
    }

    entry fun set_referral_rate<L>(
        _a: &AdminCap,
        market: &mut Market<L>,
        referral_rate: u128,
        _ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        validate_referral_rate(referral_rate as u256);
        market.referral_rate = rate::from_raw(referral_rate);

        // emit referral rate updated
        event::emit(ReferralRateUpdated { referral_rate: market.referral_rate });
    }
    
    entry fun set_fee_config<L>(
        _a: &AdminCap,
        market: &mut Market<L>,
        fee_rate_percent: u8,
        fee_collector: address,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        let fee_rate = rate::from_percent(fee_rate_percent);
        validate_config_fee_rate(rate::to_raw(fee_rate) as u256);

        if (dynamic_object_field::exists_(&market.id, FEE_CONFIG_DYNAMIC_KEY)) {
            let fee_config: &mut FeeConfig = dynamic_object_field::borrow_mut(
                &mut market.id,
                FEE_CONFIG_DYNAMIC_KEY,
            );
            
            // Check if the new values are different from the current ones to avoid redundant updates
            let current_fee_rate = fee::get_fee_rate(fee_config);
            let current_fee_collector = fee::get_fee_collector(fee_config);
            
            // Only update if there's an actual change
            if (rate::to_raw(current_fee_rate) != rate::to_raw(fee_rate) || 
                current_fee_collector != fee_collector) {
                
                fee::set_fee_config_rate(
                    fee_config,
                    fee_rate,
                    fee_collector,
                );
                
                // emit fee config updated only when there's a change
                event::emit(FeeConfigUpdated<L> {
                    fee_rate_percent,
                    fee_collector,
                });
            }
        } else {
            // create new fee config only if it doesn't exist
            let fee_config = fee::new_fee_config(
                fee_rate,
                fee_collector,
                ctx,
            );
            dynamic_object_field::add(
                &mut market.id,
                FEE_CONFIG_DYNAMIC_KEY,
                fee_config,
            );
            
            // emit fee config updated
            event::emit(FeeConfigUpdated<L> {
                fee_rate_percent,
                fee_collector,
            });
        };
    }

    // Vault Admin
    entry fun add_new_vault<L, C>(
        _a: &AdminCap,
        market: &mut Market<L>,
        weight: u256,
        max_interval: u64,
        max_price_confidence: u64,
        coin_metadata: &CoinMetadata<C>,
        feeder: &PythFeeder,
        param_multiplier: u256,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        validate_vault_weight(weight);
        assert!(!market.vaults_locked, ERR_VAULTS_ALREADY_LOCKED);

        // create reserving fee model
        let model_id = model::create_reserving_fee_model(
            decimal::from_raw(param_multiplier),
            ctx,
        );

        let vault = pool::new_vault<C>(
            weight,
            model_id,
            agg_price::new_agg_price_config(
                max_interval,
                max_price_confidence,
                coin_metadata,
                feeder,
            ),
        );
        bag::add(&mut market.vaults, VaultName<C> {}, vault);
        
        // emit vault created
        event::emit(VaultCreated<C> {});
    }

    entry fun set_vault_status<L, C>(
        _a: &AdminCap,
        market: &mut Market<L>,
        enabled: bool,
    ) {
        // check package version
        check_version(market);

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        pool::set_vault_status(vault, enabled);

        // emit vault status updated
        event::emit(VaultStatusUpdated { enabled });
    }
    
    entry fun replace_vault_feeder<L, C>(
        _a: &AdminCap,
        market: &mut Market<L>,
        feeder: &PythFeeder,
    ) {
        // check package version
        check_version(market);

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );

        agg_price::update_agg_price_config_feeder(
            pool::mut_vault_price_config(vault),
            feeder,
        );

        // emit vault feeder updated
        event::emit(VaultFeederUpdated<C> { 
            vault_name: VaultName<C> {}, 
            feeder: price_info::uid_to_inner(feeder),
        });
    }
    
    entry fun replace_vault_weight<L, C>(
        _a: &AdminCap,
        market: &mut Market<L>,
        weight: u256,
    ) {
        // check package version
        check_version(market);

        validate_vault_weight(weight);

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        pool::set_vault_weight(vault, weight);

        // emit vault weight updated
        event::emit(VaultWeightUpdated<C> { 
            vault_name: VaultName<C> {}, 
            weight,
        });
    }

    // Symbol Admin
    entry fun add_new_symbol<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        max_interval: u64,
        max_price_confidence: u64,
        coin_metadata: &CoinMetadata<I>,
        feeder: &PythFeeder,
        param_multiplier: u256,
        param_max: u128,
        max_leverage: u64,
        min_holding_duration: u64,
        max_reserved_multiplier: u64,
        min_collateral_value: u256,
        min_order_fee_value: u256,
        open_fee_bps: u128,
        decrease_fee_bps: u128,
        liquidation_threshold: u128,
        liquidation_bonus: u128,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        validate_fee_bps(open_fee_bps as u256);
        validate_fee_bps(decrease_fee_bps as u256);
        validate_liquidation_params(liquidation_threshold as u256, liquidation_bonus as u256);
        validate_leverage(max_leverage);
        validate_holding_duration(min_holding_duration);
        assert!(!market.symbols_locked, ERR_SYMBOLS_ALREADY_LOCKED);

        // create funding fee model
        let model_id = model::create_funding_fee_model(
            decimal::from_raw(param_multiplier),
            rate::from_raw(param_max),
            ctx,
        );

        // create public position config
        transfer::share_object(
            WrappedPositionConfig<I, D> {
                id: object::new(ctx),
                enabled: true,
                inner: position::new_position_config(
                    max_leverage,
                    min_holding_duration,
                    max_reserved_multiplier,
                    min_collateral_value,
                    min_order_fee_value,
                    open_fee_bps,
                    decrease_fee_bps,
                    liquidation_threshold,
                    liquidation_bonus,
                ),
            }
        );

        let symbol = pool::new_symbol(
            model_id,
            agg_price::new_agg_price_config(
                max_interval,
                max_price_confidence,
                coin_metadata,
                feeder,
            ),
        );
        bag::add(&mut market.symbols, SymbolName<I, D> {}, symbol);

        // emit symbol created
        event::emit(SymbolCreated<I, D> {});
    }

    entry fun replace_symbol_feeder<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        feeder: &PythFeeder,
    ) {
        // check package version
        check_version(market);

        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        agg_price::update_agg_price_config_feeder(
            pool::mut_symbol_price_config(symbol),
            feeder,
        );

        // emit symbol feeder updated
        event::emit(SymbolFeederUpdated<I, D> { 
            symbol_name: SymbolName<I, D> {}, 
            feeder: price_info::uid_to_inner(feeder),
        });
    }

    entry fun update_agg_price_config_params<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        max_interval: u64,
        max_price_confidence: u64,
    ) {
        // check package version
        check_version(market);

        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        agg_price::update_agg_price_config_params(
            pool::mut_symbol_price_config(symbol),
            max_interval,
            max_price_confidence,
        );

        // emit symbol params updated
        event::emit(SymbolAggPriceConfigParamsUpdated<I, D> {
            symbol_name: SymbolName<I, D> {},
            max_interval,
            max_price_confidence,
        });
    }
    
    entry fun add_collateral_to_symbol<L, C, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        _ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);

        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );
        pool::add_collateral_to_symbol<C>(symbol);

        // emit collateral added
        event::emit(CollateralAdded<C, I, D> {});
    }
    
    entry fun remove_collateral_from_symbol<L, C, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        _ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);

        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );
        pool::remove_collateral_from_symbol<C>(symbol);

        // emit collateral removed
        event::emit(CollateralRemoved<C, I, D> {});
    }
    
    entry fun set_symbol_status<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        open_enabled: bool,
        decrease_enabled: bool,
        liquidate_enabled: bool,
    ) {
        // check package version
        check_version(market);

        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );
        pool::set_symbol_status(symbol, open_enabled, decrease_enabled, liquidate_enabled);

        // emit symbol status updated
        event::emit(SymbolStatusUpdated<I, D> {
            open_enabled,
            decrease_enabled,
            liquidate_enabled,
        });
    }

    entry fun set_symbol_max_opening_size<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        limit: u256,
        enabled: bool,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        let symbol_name = SymbolName<I, D> {};
        if (dynamic_object_field::exists_(&market.id, symbol_name)) {
            let config: &mut SymbolConfig = dynamic_object_field::borrow_mut(
                &mut market.id,
                symbol_name,
            );
            config.max_opening_size = decimal::from_raw(limit);
            config.max_opening_size_enabled = enabled;
        } else {
            dynamic_object_field::add(
                &mut market.id,
                symbol_name,
                SymbolConfig {
                    id: object::new(ctx),
                    max_opening_size: decimal::from_raw(limit),
                    max_opening_size_enabled: enabled,
                    max_opening_size_per_position: decimal::zero(),
                    max_opening_size_per_position_enabled: false,
                    instant_exit_fee_config: position::default_position_instant_exit_fee_config(),
                },
            );
        }
    }

    entry fun set_symbol_max_opening_size_per_position<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        limit: u256,
        enabled: bool,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        let symbol_name = SymbolName<I, D> {};
        if (dynamic_object_field::exists_(&market.id, symbol_name)) {
            let config: &mut SymbolConfig = dynamic_object_field::borrow_mut(
                &mut market.id,
                symbol_name,
            );
            config.max_opening_size_per_position = decimal::from_raw(limit);
            config.max_opening_size_per_position_enabled = enabled;
        } else {
            dynamic_object_field::add(
                &mut market.id,
                symbol_name,
                SymbolConfig {
                    id: object::new(ctx),
                    max_opening_size: decimal::zero(),
                    max_opening_size_enabled: false,
                    max_opening_size_per_position: decimal::from_raw(limit),
                    max_opening_size_per_position_enabled: enabled,
                    instant_exit_fee_config: position::default_position_instant_exit_fee_config(),
                },
            );
        }
    }

    entry fun init_symbol_config<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        let symbol_name = SymbolName<I, D> {};
        if (!dynamic_object_field::exists_(&market.id, symbol_name)) {
            dynamic_object_field::add(
                &mut market.id,
                symbol_name,
                SymbolConfig {
                    id: object::new(ctx),
                    max_opening_size: decimal::zero(),
                    max_opening_size_enabled: false,
                    max_opening_size_per_position: decimal::zero(),
                    max_opening_size_per_position_enabled: false,
                    instant_exit_fee_config: position::default_position_instant_exit_fee_config(),
                },
            );
        }
    }

    entry fun set_symbol_instant_exit_fee_config<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        tier_1_duration_threshold: u64,
        tier_1_fee_enabled: bool,
        tier_1_fee_bps: u128,
        tier_2_duration_threshold: u64,
        tier_2_fee_enabled: bool,
        tier_2_fee_bps: u128,
        tier_3_duration_threshold: u64,
        tier_3_fee_enabled: bool,
        tier_3_fee_bps: u128,
        ctx: &mut TxContext,
    ) {
        // check package version
        check_version(market);
        let symbol_name = SymbolName<I, D> {};
        if (dynamic_object_field::exists_(&market.id, symbol_name)) {
            let config: &mut SymbolConfig = dynamic_object_field::borrow_mut(
                &mut market.id,
                symbol_name,
            );
            config.instant_exit_fee_config = position::set_position_instant_exit_fee_config(
                &mut config.instant_exit_fee_config,
                tier_1_duration_threshold,
                tier_1_fee_enabled,
                rate::from_raw(tier_1_fee_bps),
                tier_2_duration_threshold,
                tier_2_fee_enabled,
                rate::from_raw(tier_2_fee_bps),
                tier_3_duration_threshold,
                tier_3_fee_enabled,
                rate::from_raw(tier_3_fee_bps),
            );
        } else {
            dynamic_object_field::add(
                &mut market.id,
                symbol_name,
                SymbolConfig {
                    id: object::new(ctx),
                    max_opening_size: decimal::zero(),
                    max_opening_size_enabled: false,
                    max_opening_size_per_position: decimal::zero(),
                    max_opening_size_per_position_enabled: false,
                    instant_exit_fee_config: position::new_position_instant_exit_fee_config(
                        tier_1_duration_threshold,
                        rate::from_raw(tier_1_fee_bps),
                        tier_1_fee_enabled,
                        tier_2_duration_threshold,
                        rate::from_raw(tier_2_fee_bps),
                        tier_2_fee_enabled,
                        tier_3_duration_threshold,
                        rate::from_raw(tier_3_fee_bps),
                        tier_3_fee_enabled,
                    ),
                },
            );
        }
    }

    entry fun remove_symbol_from_bag<L, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        _ctx: &TxContext,
    ) {
        // check package version
        check_version(market);

        let removed_symbol: Symbol = bag::remove(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        let agg_price_config = pool::destroy_symbol(removed_symbol);

        // use_price_config to consume the variable returned
        agg_price::use_price_config(agg_price_config);

        // emit symbol removed
        event::emit(SymbolRemoved<I, D> {});
    }

    // Position Admin
    entry fun replace_position_config<I, D>(
        _a: &AdminCap,
        position_config: &mut WrappedPositionConfig<I, D>,
        max_leverage: u64,
        min_holding_duration: u64,
        max_reserved_multiplier: u64,
        min_collateral_value: u256,
        min_order_fee_value: u256,
        open_fee_bps: u128,
        decrease_fee_bps: u128,
        liquidation_threshold: u128,
        liquidation_bonus: u128,
    ) {
        validate_fee_bps(open_fee_bps as u256);
        validate_fee_bps(decrease_fee_bps as u256);
        validate_liquidation_params(liquidation_threshold as u256, liquidation_bonus as u256);
        validate_leverage(max_leverage);
        validate_holding_duration(min_holding_duration);

        position_config.inner = position::new_position_config(
            max_leverage,
            min_holding_duration,
            max_reserved_multiplier,
            min_collateral_value,
            min_order_fee_value,
            open_fee_bps,
            decrease_fee_bps,
            liquidation_threshold,
            liquidation_bonus,
        );

        // emit position config replaced
        event::emit(PositionConfigReplaced<I, D> {
            max_leverage,
            min_holding_duration,
            max_reserved_multiplier,
            min_collateral_value,
            min_order_fee_value,
            open_fee_bps,
            decrease_fee_bps,
            liquidation_threshold,
            liquidation_bonus,
        });
    }

    entry fun force_close_position<L, C, I, D>(
        _a: &AdminCap,
        clock: &Clock,
        market: &mut Market<L>,
        reserving_fee_model: &ReservingFeeModel,
        funding_fee_model: &FundingFeeModel,
        collateral_feeder: &PythFeeder,
        index_feeder: &PythFeeder,
        owner: address,
        position_id: address,
        ctx: &mut TxContext,
    ) {
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;
        let lp_supply_amount = lp_supply_amount(market);
        let long = parse_direction<D>();

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        let position_name = PositionName<C, I, D> {
            id: object::id_from_address(position_id),
            owner,
        };
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );
        let decrease_amount = position::position_amount(position);

        let collateral_price = agg_price::parse_pyth_feeder(
            pool::vault_price_config(vault),
            collateral_feeder,
            timestamp,
        );
        let index_price = agg_price::parse_pyth_feeder(
            pool::symbol_price_config(symbol),
            index_feeder,
            timestamp,
        );

        let fee_config: &FeeConfig = dynamic_object_field::borrow(&market.id, FEE_CONFIG_DYNAMIC_KEY);  
        let (referral_rate, referrer) = get_referral_data(&market.referrals, owner);
        let result = pool::decrease_position(
            vault,
            symbol,
            fee_config,
            position,
            reserving_fee_model,
            funding_fee_model,
            &collateral_price,
            &index_price,
            decimal::zero(),
            referral_rate,
            option::none(),
            long,
            decrease_amount,
            lp_supply_amount,
            timestamp,
            referrer,
        );
            
        let (to_trader, referral_rebate, fee_rebate, scard_fee_rebate, event) =
            pool::unwrap_decrease_position_result(result);

        option::destroy_none(scard_fee_rebate);

        pay_from_balance(to_trader, owner, ctx);
        pay_from_balance(referral_rebate, referrer, ctx);
        let fee_collector = fee::get_fee_collector(fee_config);
        pay_from_balance(fee_rebate, fee_collector, ctx);

        // emit decrease position
        event::emit(PositionClaimed {
            position_name: option::some(position_name),
            event,
        });
    }

    // Admin function: force settle position returns reserved to vault, and collateral to trader
    entry fun force_settle_position<L, C, I, D>(
        adminCap: &AdminCap,
        clock: &Clock,
        market: &mut Market<L>,
        owner: address,
        position_id: address,
        ctx: &mut TxContext,
    ) {
        assert!(!market.vaults_locked && !market.symbols_locked, ERR_MARKET_ALREADY_LOCKED);
        // check package version
        check_version(market);

        let timestamp = clock::timestamp_ms(clock) / 1000;

        let vault: &mut Vault<C> = bag::borrow_mut(
            &mut market.vaults,
            VaultName<C> {},
        );
        let symbol: &mut Symbol = bag::borrow_mut(
            &mut market.symbols,
            SymbolName<I, D> {},
        );

        let position_name = PositionName<C, I, D> {
            id: object::id_from_address(position_id),
            owner,
        };
        let position: &mut Position<C> = bag::borrow_mut(
            &mut market.positions,
            position_name,
        );

        let collateral = pool::force_settle_position(
            adminCap,
            vault,
            symbol,
            position,
        );

        // return collateral back to trader
        pay_from_balance(collateral, owner, ctx);

        event::emit(ForcePositionSettled<C, I, D> {
            position_name,
            timestamp,
        });
    }

    entry fun force_clear_closed_position<L, C, I, D>(
        _a: &AdminCap,
        market: &mut Market<L>,
        position_id: address,
        owner: address,
        _ctx: &TxContext,
    ) {
        // check package version
        check_version(market);

        let position_name = PositionName<C, I, D> {
            id: object::id_from_address(position_id),
            owner,
        };
        let position: Position<C> = bag::remove(
            &mut market.positions,
            position_name,
        );

        position::destroy_position(position);
        event::emit(ForcePositionCleared<C, I, D> { position_name });
    }

    // Order Cleanup Admin Functions
    entry fun force_clear_executed_open_position_order<L, C, I, D, F>(
        _a: &AdminCap,
        market: &mut Market<L>,
        owner: address,
        order_id: address,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_FORCE_CLEAR_EXECUTED_OPEN_POSITION_ORDER),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let order_name = OrderName<C, I, D, F> {
            id: object::id_from_address(order_id),
            owner,
            position_id: option::none(),
        };
        
        // Only proceed if the order exists in the bag
        if (bag::contains(&market.orders, order_name)) {
            let order: OpenPositionOrder<C, F> = bag::remove(&mut market.orders, order_name);
            
            // Destroy the order and handle any remaining balances
            // These should be zero for executed orders, but we handle them safely
            let (collateral, fee) = orders::destroy_open_position_order(order);
            
            // If there are any remaining balances (shouldn't happen for executed orders),
            // return them to the original order owner
            pay_from_balance(collateral, owner, ctx);
            pay_from_balance(fee, owner, ctx);
            
            // Emit order cleared event
            event::emit(OrderCleared { order_name });
        };
    }
    
    entry fun force_clear_executed_decrease_position_order<L, C, I, D, F>(
        _a: &AdminCap,
        market: &mut Market<L>,
        owner: address,
        order_id: address,
        position_id: Option<address>,
        ctx: &mut TxContext,
    ) {
        assert!(!is_function_disabled(
            market,
            new_function_mask(market, FUNC_FORCE_CLEAR_EXECUTED_DECREASE_POSITION_ORDER),
        ), ERR_FUNCTION_VERSION_EXPIRED);
        // check package version
        check_version(market);

        let position_id_opt = if (option::is_some(&position_id)) {
            option::some(object::id_from_address(option::destroy_some(position_id)))
        } else {
            option::none()
        };
        
        let order_name = OrderName<C, I, D, F> {
            id: object::id_from_address(order_id),
            owner,
            position_id: position_id_opt,
        };
        
        // Only proceed if the order exists in the bag
        if (bag::contains(&market.orders, order_name)) {
            let order: DecreasePositionOrder<F> = bag::remove(&mut market.orders, order_name);
            
            // Destroy the order and handle any remaining fee
            // This should be zero for executed orders, but we handle it safely
            let fee = orders::destroy_decrease_position_order(order);
            
            // If there is any remaining fee (shouldn't happen for executed orders),
            // return it to the original order owner
            pay_from_balance(fee, owner, ctx);
            
            // Emit order cleared event
            event::emit(OrderCleared { order_name });
        };
    }

    /// Admin function to add liquidity directly to a vault
    entry fun admin_add_liquidity_to_vault<L, C>(
        _a: &AdminCap,
        market: &mut Market<L>,
        deposit: Coin<C>,
        ctx: &mut TxContext,
    ) {
        assert!(
            !is_function_disabled(market, new_function_mask(market, FUNC_ADMIN_ADD_LIQUIDITY)),
            ERR_FUNCTION_VERSION_EXPIRED
        );
        // check package version
        check_version(market);

        let depositer = tx_context::sender(ctx);
        let deposit_amount = coin::value(&deposit);

        let vault: &mut Vault<C> = bag::borrow_mut(&mut market.vaults, VaultName<C> {});

        let (_, after_liquidity) = pool::admin_add_liquidity_to_vault(
            _a,
            vault,
            coin::into_balance(deposit),
        );

        // Emit AdminLiquidityAdded event
        event::emit(AdminLiquidityAdded<C> {
            depositer,
            deposit_amount,
            after_liquidity,
        });
    }
}
