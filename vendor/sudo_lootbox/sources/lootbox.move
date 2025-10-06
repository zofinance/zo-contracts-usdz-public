module sudo_lootbox::lootbox {

    use std::string::{ Self };

    use sui::event;
    use sui::transfer;
    use sui::bag::{Self, Bag};
    use sui::coin::{Self, Coin, CoinMetadata};
    use sui::display::{ Self };
    use sui::object::{Self, ID, UID};
    use sui::package::{Self, Publisher};
    use sui::balance::{Self, Balance};
    use sui::tx_context::{Self, TxContext};
    use std::{ u64 };

    // === Structs ===

    struct LOOTBOX has drop {}

    struct AdminCap has key, store {
        id: UID,
    }

    struct LootboxTreasury has key {
        id: UID,
        prize_pools_locked: bool,
        prize_pools: Bag,
    }

    struct Lootbox has key, store {
        id: UID,
        magic: u64,
        tier: u8,
        expiration_epoch: u64,
    }

    struct LootboxWithAmount<phantom C> has key, store {
        id: UID,
        amount: u64,
        expiration_epoch: u64,
    }

    struct LootboxSettings has key {
        id: UID,
        prize_tier_0: u64,
        prize_tier_0_probability: u64,
        prize_tier_1: u64,
        prize_tier_1_probability: u64,
        prize_tier_2: u64,
        prize_tier_2_probability: u64,
        seed: u64,
    }

    // === Tag structs ===

    /// `PrizePoolName` is a tag struct to indicate the prize_pool with collateral coin type.
    struct PrizePoolName<phantom C> has copy, drop, store {}

    // === Storage ===

    struct PrizePool<phantom C> has store {
        enabled: bool,

        last_update: u64,
        liquidity: Balance<C>,
    }

    // === Events ===

    struct Deposited<phantom C> has copy, drop {
        deposit_amount: u64,
    }

    struct Withdrawn<phantom C> has copy, drop {
        withdraw_value: u64,
    }

    struct LootboxCreated has copy, drop {
        prize_pools_parent: ID,
    }

    struct LootboxOpened<phantom C> has copy, drop {
        lootbox_opener: address,
        price_value: u64,
    }

    struct LootboxIssued has copy, drop {
        lootbox: ID,
    }

    struct PrizePoolCreated<phantom C> has copy, drop {}

    // === Constants ===

    const PRIZE_TIER_0: u64 = 0;
    const PRIZE_TIER_1: u64 = 0;
    const PRIZE_TIER_2: u64 = 0;
    const DEFAULT_VALUE: u64 = 0;

    const PRIZE_TIER_0_PROBABILITY: u64 = 1;
    const PRIZE_TIER_1_PROBABILITY: u64 = 1;
    const PRIZE_TIER_2_PROBABILITY: u64 = 1;

    const LOOTBOX_EXPIRATION_EPOCHS: u64 = 30;

    const TIER_0: u8 = 0;
    const TIER_1: u8 = 1;
    const TIER_2: u8 = 2;

    // === Errors ===

    // prize_pool errors
    const ERR_PRIZE_POOL_DISABLED: u64 = 1;
    const ERR_INSUFFICIENT_LIQUIDITY: u64 = 2;

    // deposit or withdraw errors
    const ERR_INVALID_DEPOSIT_AMOUNT: u64 = 3;

    const ERR_LOOTBOX_EXPIRED: u64 = 4;

    fun init(otw: LOOTBOX, ctx: &mut TxContext,) {
        let publisher = package::claim(otw, ctx);

        let admin_cap = AdminCap {id: object::new(ctx),};

        let settings = LootboxSettings {
            id: object::new(ctx),
            prize_tier_0: PRIZE_TIER_0,
            prize_tier_0_probability: PRIZE_TIER_0_PROBABILITY,
            prize_tier_1: PRIZE_TIER_1,
            prize_tier_1_probability: PRIZE_TIER_1_PROBABILITY,
            prize_tier_2: PRIZE_TIER_2,
            prize_tier_2_probability: PRIZE_TIER_2_PROBABILITY,
            seed: DEFAULT_VALUE,
        };

        let lootbox_display = display::new<Lootbox>(&publisher, ctx);
        display::add(
            &mut lootbox_display,
            string::utf8(b"name"),
            string::utf8(b"SLP Lootbox")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"description"),
            string::utf8(
                b"A mysterious SLP lootbox. Try your luck!"
            )
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"link"),
            string::utf8(b"https://www.sudo.finance/")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"project_url"),
            string::utf8(b"https://scard.sudo.finance/")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"creator"),
            string::utf8(b"Sudo Finance")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"image_url"),
            string::utf8(
                b"https://img.sudofinance.xyz/slootbox/lootbox.webp"
            )
        );
        display::update_version(&mut lootbox_display);

        transfer::public_transfer(admin_cap, tx_context::sender(ctx));
        transfer::public_transfer(publisher, tx_context::sender(ctx));
        transfer::public_transfer(
            lootbox_display,
            tx_context::sender(ctx)
        );

        transfer::share_object(settings);
    }

    // === Admin functions ===
    #[allow(lint(self_transfer))]
    public fun create_lootbox_with_amount_display<C>(
        _a: &AdminCap,
        publisher: &Publisher,
        ctx: &mut TxContext,
    ) {
        let lootbox_display = display::new<LootboxWithAmount<C>>(publisher, ctx);
        display::add(
            &mut lootbox_display,
            string::utf8(b"name"),
            string::utf8(b"SLP Lootbox")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"description"),
            string::utf8(b"SLP Lootbox for your gains!")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"link"),
            string::utf8(b"https://www.sudo.finance/")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"project_url"),
            string::utf8(b"https://scard.sudo.finance/")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"creator"),
            string::utf8(b"Sudo Finance")
        );
        display::add(
            &mut lootbox_display,
            string::utf8(b"image_url"),
            string::utf8(
                b"https://img.sudofinance.xyz/slootbox/lootbox.webp"
            )
        );
        display::update_version(&mut lootbox_display);

        transfer::public_transfer(
            lootbox_display,
            tx_context::sender(ctx)
        );
    }

    public fun create_lootbox_treasury(_a: &AdminCap, ctx: &mut TxContext,) {
        let lootbox_treasury: LootboxTreasury = LootboxTreasury {
            id: object::new(ctx),
            prize_pools_locked: false,
            prize_pools: bag::new(ctx),
        };
        // emit lootbox_treasury created
        event::emit(
            LootboxCreated {
                prize_pools_parent: object::id(&lootbox_treasury.prize_pools),
            }
        );

        transfer::share_object(lootbox_treasury);
    }

    public fun add_new_prize_pool<C>(
        _a: &AdminCap,
        lootbox_treasury: &mut LootboxTreasury,
    ) {
        let prize_pool = PrizePool<C> {
            enabled: true,
            last_update: 0,
            liquidity: balance::zero(),
        };

        bag::add(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {},
            prize_pool
        );

        // emit prize_pool created
        event::emit(PrizePoolCreated<C> {});
    }

    public fun deposit<C>(
        _a: &AdminCap,
        lootbox_treasury: &mut LootboxTreasury,
        deposit: Coin<C>,
    ) {
        let deposit_amount = coin::value(&deposit);
        let prize_pool: &mut PrizePool<C> = bag::borrow_mut(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {}
        );

        assert!(
            prize_pool.enabled,
            ERR_PRIZE_POOL_DISABLED
        );
        assert!(
            deposit_amount > 0,
            ERR_INVALID_DEPOSIT_AMOUNT
        );

        balance::join(
            &mut prize_pool.liquidity,
            coin::into_balance(deposit)
        );

        // emit deposited
        event::emit(Deposited<C> {deposit_amount,});
    }

    public fun withdraw<C>(
        _a: &AdminCap,
        lootbox_treasury: &mut LootboxTreasury,
        withdraw_amount: u64,
        ctx: &mut TxContext,
    ) {
        let receiver = tx_context::sender(ctx);
        let prize_pool: &mut PrizePool<C> = bag::borrow_mut(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {}
        );

        assert!(
            prize_pool.enabled,
            ERR_PRIZE_POOL_DISABLED
        );
        assert!(
            withdraw_amount <= balance::value(&prize_pool.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        let withdraw = balance::split(
            &mut prize_pool.liquidity,
            withdraw_amount
        );
        let withdraw_value = balance::value(&withdraw);
        pay_from_balance(withdraw, receiver, ctx);

        // emit withdrawn
        event::emit(Withdrawn<C> {withdraw_value,});
    }

    /// Update the mint settings.
    public fun admin_update_lootbox_settings(
        _: &AdminCap,
        prize_tier_0: u64,
        prize_tier_0_probability: u64,
        prize_tier_1: u64,
        prize_tier_1_probability: u64,
        prize_tier_2: u64,
        prize_tier_2_probability: u64,
        seed: u64,
        settings: &mut LootboxSettings,
    ) {
        settings.prize_tier_0 = prize_tier_0;
        settings.prize_tier_0_probability = prize_tier_0_probability;
        settings.prize_tier_1 = prize_tier_1;
        settings.prize_tier_1_probability = prize_tier_1_probability;
        settings.prize_tier_2 = prize_tier_2;
        settings.prize_tier_2_probability = prize_tier_2_probability;
        settings.seed = seed;
    }

    /// Issue a lootbox to an address.
    public fun admin_issue_lootbox(
        _: &AdminCap,
        tier: u8,
        beneficiary: address,
        settings: &mut LootboxSettings,
        ctx: &mut TxContext,
    ) {
        let lootbox = Lootbox {
            id: object::new(ctx),
            magic: settings.seed,
            tier: tier,
            expiration_epoch: tx_context::epoch(ctx) + LOOTBOX_EXPIRATION_EPOCHS,
        };

        settings.seed = settings.seed + 1;

        // emit lootbox issuance
        event::emit(
            LootboxIssued {lootbox: object::id(&lootbox),}
        );

        transfer::transfer(lootbox, beneficiary);
    }

    public fun admin_issue_lootbox_with_amount<C>(
        _: &AdminCap,
        amount: u64,
        beneficiary: address,
        ctx: &mut TxContext,
    ) {
        let lootbox = LootboxWithAmount<C> {
            id: object::new(ctx),
            amount: amount,
            expiration_epoch: tx_context::epoch(ctx) + LOOTBOX_EXPIRATION_EPOCHS,
        };

        // emit lootbox issuance
        event::emit(
            LootboxIssued {lootbox: object::id(&lootbox),}
        );

        transfer::transfer(lootbox, beneficiary);
    }

    // === Entry functions ===

    entry fun open_lootbox<C>(
        lootbox_treasury: &mut LootboxTreasury,
        lootbox: Lootbox,
        coin_metadata: &CoinMetadata<C>,
        settings: &LootboxSettings,
        ctx: &mut TxContext,
    ) {
        let Lootbox {id, magic, tier, expiration_epoch} = lootbox;

        assert!(
            tx_context::epoch(ctx) < expiration_epoch,
            ERR_LOOTBOX_EXPIRED
        );

        // Burn lootbox
        object::delete(id);

        let precision = u64::pow(
            10,
            coin::get_decimals(coin_metadata)
        );

        let prize_amount = get_prize_amount(magic, tier, precision, settings);

        // Split coin from prize_pool
        let prize_pool: &mut PrizePool<C> = bag::borrow_mut(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {}
        );

        assert!(
            prize_pool.enabled,
            ERR_PRIZE_POOL_DISABLED
        );
        assert!(
            prize_amount <= balance::value(&prize_pool.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        let price_balance = balance::split(
            &mut prize_pool.liquidity,
            prize_amount
        );
        let price_value = balance::value(&price_balance);

        let lootbox_opener = tx_context::sender(ctx);
        // Transfer coin to tx sender
        pay_from_balance(price_balance, lootbox_opener, ctx);

        // emit LootboxOpened
        event::emit(
            LootboxOpened<C> {lootbox_opener, price_value,}
        );
    }

    entry fun open_lootbox_with_amount<C>(
        lootbox_treasury: &mut LootboxTreasury,
        lootbox_with_amount: LootboxWithAmount<C>,
        coin_metadata: &CoinMetadata<C>,
        ctx: &mut TxContext,
    ) {
        let LootboxWithAmount {id, amount, expiration_epoch} = lootbox_with_amount;

        assert!(
            tx_context::epoch(ctx) < expiration_epoch,
            ERR_LOOTBOX_EXPIRED
        );

        let precision = u64::pow(
            10,
            coin::get_decimals(coin_metadata)
        );
        let prize_amount = amount * precision;

        // Burn lootbox
        object::delete(id);

        // Split coin from prize_pool
        let prize_pool: &mut PrizePool<C> = bag::borrow_mut(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {}
        );

        assert!(
            prize_pool.enabled,
            ERR_PRIZE_POOL_DISABLED
        );
        assert!(
            prize_amount <= balance::value(&prize_pool.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        let price_balance = balance::split(
            &mut prize_pool.liquidity,
            prize_amount
        );
        let price_value = balance::value(&price_balance);

        let lootbox_opener = tx_context::sender(ctx);
        // Transfer coin to tx sender
        pay_from_balance(price_balance, lootbox_opener, ctx);

        // emit LootboxOpened
        event::emit(
            LootboxOpened<C> {lootbox_opener, price_value,}
        );
    }

    // === Public functions ===
    public entry fun open_lootbox_public<C>(
        lootbox_treasury: &mut LootboxTreasury,
        lootbox: Lootbox,
        coin_metadata: &CoinMetadata<C>,
        settings: &LootboxSettings,
        ctx: &mut TxContext,
    ) {
        let Lootbox {id, magic, tier, expiration_epoch} = lootbox;

        assert!(
            tx_context::epoch(ctx) < expiration_epoch,
            ERR_LOOTBOX_EXPIRED
        );

        // Burn lootbox
        object::delete(id);

        let precision = u64::pow(
            10,
            coin::get_decimals(coin_metadata)
        );

        let prize_amount = get_prize_amount(magic, tier, precision, settings);

        // Split coin from prize_pool
        let prize_pool: &mut PrizePool<C> = bag::borrow_mut(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {}
        );

        assert!(
            prize_pool.enabled,
            ERR_PRIZE_POOL_DISABLED
        );
        assert!(
            prize_amount <= balance::value(&prize_pool.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        let price_balance = balance::split(
            &mut prize_pool.liquidity,
            prize_amount
        );
        let price_value = balance::value(&price_balance);

        let lootbox_opener = tx_context::sender(ctx);
        // Transfer coin to tx sender
        pay_from_balance(price_balance, lootbox_opener, ctx);

        // emit LootboxOpened
        event::emit(
            LootboxOpened<C> {lootbox_opener, price_value,}
        );
    }

    public entry fun open_lootbox_with_amount_public<C>(
        lootbox_treasury: &mut LootboxTreasury,
        lootbox_with_amount: LootboxWithAmount<C>,
        coin_metadata: &CoinMetadata<C>,
        ctx: &mut TxContext,
    ) {
        let LootboxWithAmount {id, amount, expiration_epoch} = lootbox_with_amount;

        assert!(
            tx_context::epoch(ctx) < expiration_epoch,
            ERR_LOOTBOX_EXPIRED
        );

        let precision = u64::pow(
            10,
            coin::get_decimals(coin_metadata)
        );
        let prize_amount = amount * precision;

        // Burn lootbox
        object::delete(id);

        // Split coin from prize_pool
        let prize_pool: &mut PrizePool<C> = bag::borrow_mut(
            &mut lootbox_treasury.prize_pools,
            PrizePoolName<C> {}
        );

        assert!(
            prize_pool.enabled,
            ERR_PRIZE_POOL_DISABLED
        );
        assert!(
            prize_amount <= balance::value(&prize_pool.liquidity),
            ERR_INSUFFICIENT_LIQUIDITY,
        );

        let price_balance = balance::split(
            &mut prize_pool.liquidity,
            prize_amount
        );
        let price_value = balance::value(&price_balance);

        let lootbox_opener = tx_context::sender(ctx);
        // Transfer coin to tx sender
        pay_from_balance(price_balance, lootbox_opener, ctx);

        // emit LootboxOpened
        event::emit(
            LootboxOpened<C> {lootbox_opener, price_value,}
        );
    }

    // === Internal functions ===

    fun pay_from_balance<T>(
        balance: Balance<T>,
        receiver: address,
        ctx: &mut TxContext,
    ) {
        if (balance::value(&balance) > 0) {
            transfer::public_transfer(
                coin::from_balance(balance, ctx),
                receiver
            );
        } else {
            balance::destroy_zero(balance);
        }
    }

    fun get_prize_amount(
        magic: u64,
        tier: u8,
        precision: u64,
        settings: &LootboxSettings,
    ): u64 {
        if (tier == TIER_0) {
            if (magic % settings.prize_tier_0_probability == 0) {
                settings.prize_tier_0 * precision
            } else { DEFAULT_VALUE }
        }
        else if (tier == TIER_1) {
            if (magic % settings.prize_tier_1_probability == 0) {
                settings.prize_tier_1 * precision
            }
            else { DEFAULT_VALUE }
        }
        else if (tier == TIER_2) {
            if (magic % settings.prize_tier_2_probability == 0) {
                settings.prize_tier_2 * precision
            }
            else { DEFAULT_VALUE }
        }
        else { DEFAULT_VALUE }
    }
}
