/// Defines a fixed-point rate type with 18 digits of decimal precision.

module zo_core::rate {

    // Unsigned Rate
    public struct Rate has copy, drop, store {
        value: u128,
    }

    // Identity
    const WAD: u128 = 1_000_000_000_000_000_000; // 1e18
    // Half of identity - defined as a mathematical relationship
    const HALF_WAD: u128 = WAD / 2; // 5e17
    // Scale for percentages - defined as a mathematical relationship (1% of WAD)
    const PERCENT_SCALER: u128 = WAD / 100; // 1e16
    // Scale for permillages - defined as a mathematical relationship (1/10 of PERCENT_SCALER)
    const PERMILLE_SCALER: u128 = PERCENT_SCALER / 10; // 1e15
    // Scale for permyriad - defined as a mathematical relationship (1/10 of PERMILLE_SCALER)
    const PERMYRIAD_SCALER: u128 = PERMILLE_SCALER / 10; // 1e14
    const MAX_U64: u128 = 18_446_744_073_709_551_615; // 0xFFFF_FFFF_FFFF_FFFF
    // Maximum u128 value
    const MAX_U128: u128 = 340_282_366_920_938_463_463_374_607_431_768_211_455; // 0xFFFF_FFFF_FFFF_FFFF_FFFF_FFFF_FFFF_FFFF
    // Maximum rate value - defined as a mathematical relationship
    const RATE_MAX: u128 = MAX_U128;

    // Error codes
    const ERR_RATE_OVERFLOW: u64 = 1;
    const ERR_RATE_DIVISION_BY_ZERO: u64 = 2;

    public fun one(): Rate {
        Rate { value: WAD }
    }

    public fun zero(): Rate {
        Rate { value: 0 }
    }

    public fun from_raw(value: u128): Rate {
        assert!(value <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate { value }
    }

    public fun from_percent(percent: u8): Rate {
        Rate {
            value: (percent as u128) * PERCENT_SCALER
        }
    }

    public fun from_permille(permille: u16): Rate {
        assert!((permille as u128) * PERMILLE_SCALER <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate {
            value: (permille as u128) * PERMILLE_SCALER
        }
    }

    public fun from_permyriad(permyriad: u16): Rate {
        assert!((permyriad as u128) * PERMYRIAD_SCALER <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate {
            value: (permyriad as u128) * PERMYRIAD_SCALER
        }
    }

    public fun from_u64(value: u64): Rate {
        assert!((value as u128) * WAD <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate {
            value: (value as u128) * WAD,
        }
    }

    public fun to_raw(rate: Rate): u128 {
        rate.value
    }

    public fun round_u64(rate: Rate): u64 {
        let result = (HALF_WAD + rate.value) / WAD;
        assert!(result <= MAX_U64, ERR_RATE_OVERFLOW);
        (result as u64)
    }

    public fun eq(self: &Rate, other: &Rate): bool {
        self.value == other.value
    }

    public fun lt(self: &Rate, other: &Rate): bool {
        self.value < other.value
    }

    public fun le(self: &Rate, other: &Rate): bool {
        self.value <= other.value
    }

    public fun gt(self: &Rate, other: &Rate): bool {
        self.value > other.value
    }

    public fun ge(self: &Rate, other: &Rate): bool {
        self.value >= other.value
    }

    public fun is_zero(self: &Rate): bool {
        self.value == 0
    }

    public fun is_one(self: &Rate): bool {
        self.value == WAD
    }

    public fun diff(a: Rate, b: Rate): Rate {
        let value = if (a.value > b.value) {
            a.value - b.value
        } else {
            b.value - a.value
        };
        Rate { value }
    }

    public fun add(a: Rate, b: Rate): Rate {
        let result = a.value + b.value;
        assert!(result <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate { value: result }
    }

    public fun sub(a: Rate, b: Rate): Rate {
        let result = a.value - b.value;
        assert!(result <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate { value: result }
    }

    public fun mul_with_u64(a: Rate, b: u64): Rate {
        let result = a.value * (b as u128);
        assert!(result <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate { value: result }
    }

    public fun div_by_u64(a: Rate, b: u64): Rate {
        assert!(b > 0, ERR_RATE_DIVISION_BY_ZERO);
        let result = a.value / (b as u128);
        assert!(result <= RATE_MAX, ERR_RATE_OVERFLOW);
        Rate { value: result }
    }
}