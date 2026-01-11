# ZO Finance Contracts On Sui Blockchain

![CI](https://github.com/AdekunleBamz/zo-contracts-usdz-public/actions/workflows/ci.yml/badge.svg)

## 0. Deployments

### 0.1 Deployments for Testnet

[Testnet Deployments](./deployments-testnet.json)


## 1. Prerequisites

- Install Sui client(server version should be same as the client version)
    - Testnet: `cargo install --locked --git https://github.com/MystenLabs/sui.git --tag testnet-v1.40.1 sui --force`
    - Mainnet: `cargo install --locked --git https://github.com/MystenLabs/sui.git --tag mainnet-v1.39.3 sui --force`

- Choose a proper network Move.toml file.
    - Testnet: 
        - `zo-core/Move.testnet.toml` => `zo-core/Move.toml`
        - `vendor/pyth/Move.testnet.toml` => `vendor/pyth/Move.toml`
        - `vendor/wormhole/Move.testnet.toml` => `vendor/wormhole/Move.toml`
        - `vendor/sudo_nft/Move.testnet.toml` => `vendor/sudo_nft/Move.toml`
        - `vendor/sudo_lootbox/Move.testnet.toml` => `vendor/sudo_lootbox/Move.toml`
    - Mainnet: 
        - `zo-core/Move.mainnet.toml` => `zo-core/Move.toml`
        - `vendor/pyth/Move.mainnet.toml` => `vendor/pyth/Move.toml`
        - `vendor/wormhole/Move.mainnet.toml` => `vendor/wormhole/Move.toml`
        - `vendor/sudo_nft/Move.mainnet.toml` => `vendor/sudo_nft/Move.toml`
        - `vendor/sudo_lootbox/Move.mainnet.toml` => `vendor/sudo_lootbox/Move.toml`

- PythFeed: Add your PythFeed addresses to `deployments-testnet.json` or `deployments-mainnet.json`

## 2. Deploy zo-core

### 2.1 Deploy zo-core

```bash
cd zo-core
./scripts/deploy.py
```

### 2.2 Deploy virtual coins

```bash
cd virtual-coins
./scripts/deploy.py
```

## 3. Adjust zo-core config

### 3.1 Set fee config

```bash
cd zo-core
./scripts/set_fee_config.py
```

### 3.2 Deploy virtual coins

```bash
cd virtual-coins
./scripts/deploy.py
```

## 4. add_collaterals

```bash
cd zo-core
./scripts/add_collaterals.py
```

## 5. add_symbols

```bash
cd zo-core
./scripts/add_symbols.py
```

## 6. add_vault

```bash
cd zo-core
./scripts/add_vault.py
```