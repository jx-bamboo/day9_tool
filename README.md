# 概述

Binance Smart Chain 批量转账与地址管理系统，仅限内部使用

# 说明
- 本地测试主网需要手动切换节点api【services/balance_service.rb】
  - https://bsc-testnet.infura.io/v3/api_key
  - https://bsc-mainnet.infura.io/v3/api_key
- 测试网络的tBNB需要手动更改Token表的token_type字段值为native 
- 导入 BEP20 时 chain_id 自动取当前 RPC 网络（本地/测试环境 97，正式环境 56）
- 交易、归拢、分发的签名链 ID 与 PancakeSwap 路由也以当前 RPC 网络为准，无需手动改 chain_id
