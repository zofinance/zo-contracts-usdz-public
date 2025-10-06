module zo_core::referral {
    use zo_core::rate::Rate;

    /// `Referral` is a struct that contains the referrer and the rebate rate.
    public struct Referral has store {
        referrer: address,
        /// `rebate_rate` is designed to be unique for each referral holder,
        /// which supports modifying in future.
        rebate_rate: Rate,
    }

    public(package) fun new_referral(
        referrer: address,
        rebate_rate: Rate,
    ): Referral {
        Referral { referrer, rebate_rate }
    }

    public fun get_referrer(referral: &Referral): address {
        referral.referrer
    }

    public fun get_rebate_rate(referral: &Referral): Rate {
        referral.rebate_rate
    }
}
