#! /bin/bash

# Testnet
# PackageId: 0xabf837e98c26087cba0883c0a7a28326b1fa3c5e1e2c5abdb486f9e8f594c837
# StateId: 0x2d82612a354f0b7e52809fc2845642911c7190404620cec8688f68808f8800d8

sui client call --package 0xabf837e98c26087cba0883c0a7a28326b1fa3c5e1e2c5abdb486f9e8f594c837 --module state --function get_price_info_object_id --args 0x243759059f4c3111179da5878c12f68d612c21a8d54d85edc86164bb18be1c7c $1  --dev-inspect