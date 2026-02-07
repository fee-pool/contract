# Fee Pool Smart Contracts

链游奖励资金池智能合约，基于 Solidity + Foundry 开发。为多款链游提供可复用的奖励资金池，保证玩家公平分配和资金安全。

## 业务概述

平台提供一套资金池合约模板，游戏方配置窗口、费率、分配规则并注入激励；玩家在窗口期购票参与游戏；游戏服务器签名上报积分；窗口结束后由 Keeper 或人工结算，前 N 名领取奖励，人数不足则退款并返还激励。

## 合约模块

### PoolFactory

资金池工厂合约，负责创建和管理所有资金池实例。

- 存储全局平台费率 (`platformFeeRate`, bps) 和平台收款地址
- `createPool`：校验费率与窗口范围，部署 GamePool 实例
- 记录 `providerPool` 列表，追踪游戏方与资金池的关系
- 管理 RuleTemplate 模板地址

### GamePool

资金池核心合约，管理单个资金池的完整生命周期。

**核心功能：**

- **购票** (`buyTicket`)：窗口期内玩家支付入场，支持一次多张或多笔累计
- **积分提交** (`submitScore`)：游戏服务器签名授权，含 nonce 防重放、有效期校验
- **排行榜维护**：topN 最小堆 + joinTime 断序，提交积分时实时更新
- **结算** (`settleRound`)：根据排行榜分配奖励，支持等额/阶梯分配
- **退款** (`claimRefund`)：人数不足时按公式退还奖池部分（手续费不退）
- **激励注入** (`injectPrize`)：游戏方注入激励资金，支持可选捐献比例
- **手续费提取**：平台方/游戏方分别累积可提取
- **暂停/废弃**：暂停阻止新操作但不影响已有领取，废弃需保障所有轮次完成

**轮次状态机：**

```
CREATED → ACTIVE → SETTLING → CLAIMING → COMPLETED → (startNewRound)
                            → REFUNDING → COMPLETED
```

### RuleTemplate

规则模板合约，存储和管理奖励分配规则模板。

- 模板 CRUD 操作
- 分配比例校验（阶梯比例之和必须为 10000）
- 系统预设模板 + 游戏方自定义模板

## 数据结构

```solidity
// 资金池配置
struct PoolConfig {
    address provider;           // 游戏方地址
    uint256 ticketPrice;        // 票价
    uint256 windowDuration;     // 窗口时长 (60s ~ 30d)
    uint256 topN;               // 前 N 名获奖
    uint256 providerFeeRate;    // 游戏方费率 (bps)
    uint8   distributionRule;   // 0=等额, 1=阶梯
    uint256[] tierRatios;       // 阶梯比例, sum=10000
    uint256 donationFeeRate;    // 捐献比例 (bps)
    uint8   scoreMode;          // 0=覆盖, 1=累加
    uint8   settlementMode;     // 0=自动, 1=手动
    uint256 minPlayers;         // 最低玩家数, 0=不限
    bool    allowMultiTicket;   // 是否允许多次购票
}

// 轮次状态
enum RoundStatus { CREATED, ACTIVE, SETTLING, CLAIMING, REFUNDING, COMPLETED }
```

## 参与角色

| 角色 | 核心操作 |
|------|---------|
| 平台方 (Platform) | 设置平台费率、兜底结算、提取平台手续费 |
| 游戏方 (Game Provider) | 创建资金池、配置规则、注入激励、提取收益 |
| 玩家 (Player) | 购票、查看排行榜、领取奖励/退款 |
| 游戏服务器 | 签名授权积分上报 |
| Keeper | 自动触发窗口结算 |

## 安全设计

- **签名防作弊**：message 绑定合约地址、轮次、玩家、sessionId、score、timestamp、nonce；nonce 单调递增
- **重入防护**：ReentrancyGuard + Checks-Effects-Interactions 模式
- **配置变更保护**：`onlyBetweenRounds` 修饰符，关键配置仅轮次间可修改
- **费率上限**：`platformFeeRate + providerFeeRate <= 5000` (50%)
- **精度处理**：最后一名领取剩余 wei，避免精度漏出

## 技术栈

- Solidity
- Foundry (编译、测试、部署)

## 快速开始

```bash
# 安装依赖
forge install

# 编译合约
forge build

# 运行测试
forge test

# 部署 (以本地 anvil 为例)
forge script script/Deploy.s.sol --rpc-url http://localhost:8545 --broadcast
```

## 部署顺序

1. 部署 RuleTemplate 合约
2. 部署 PoolFactory 合约，设置平台费率和收款地址
3. 部署 GamePool 模板/实现库
4. 创建系统预设规则模板
