FORGE ?= $(shell command -v forge || echo $(HOME)/.foundry/bin/forge)
JQ ?= $(shell command -v jq || echo /opt/homebrew/bin/jq)

CONTRACTS_DIR := contracts
ABIS_DIR := deployments/abis

.PHONY: build test export-abi dry-run deploy-local deploy-mainnet

build:
	$(FORGE) build --sizes --root $(CONTRACTS_DIR)

test:
	$(FORGE) test -vv --root $(CONTRACTS_DIR)

export-abi: build
	mkdir -p $(ABIS_DIR)
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/WKRON.sol/WKRON.json > $(ABIS_DIR)/WKRON.json
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/KronSwapFactory.sol/KronSwapFactory.json > $(ABIS_DIR)/KronSwapFactory.json
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/KronSwapPair.sol/KronSwapPair.json > $(ABIS_DIR)/KronSwapPair.json
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/KronSwapRouter02.sol/KronSwapRouter02.json > $(ABIS_DIR)/KronSwapRouter02.json
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/KronUSDT.sol/KronUSDT.json > $(ABIS_DIR)/KronUSDT.json
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/KronBridgeVault.sol/KronBridgeVault.json > $(ABIS_DIR)/KronBridgeVault.json
	$(JQ) '.abi' $(CONTRACTS_DIR)/out/KronBridge.sol/KronBridge.json > $(ABIS_DIR)/KronBridge.json

dry-run:
	$(FORGE) script $(CONTRACTS_DIR)/script/DeploySwap.s.sol:DeploySwap --chain-id 89601 --root $(CONTRACTS_DIR)

deploy-local:
	$(FORGE) script $(CONTRACTS_DIR)/script/DeploySwap.s.sol:DeploySwap --rpc-url kron_local --broadcast --root $(CONTRACTS_DIR)

deploy-mainnet:
	$(FORGE) script $(CONTRACTS_DIR)/script/DeploySwap.s.sol:DeploySwap --rpc-url kron_mainnet --broadcast --verify --verifier blockscout --verifier-url https://scan.kron.homes/api/ --root $(CONTRACTS_DIR)
