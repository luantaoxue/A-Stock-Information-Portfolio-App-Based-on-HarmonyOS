/**
 * @file AlertRule.ets
 * @description 提醒体系的数据模型：条件类型、逻辑组合枚举、单条提醒条件、
 * 提醒规则与触发历史。AlertEngine 依据这些模型进行规则持久化与实时评估，
 * AlertCenterPage / AlertRuleEditPage 依据它们完成规则的管理与编辑。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 条件类型枚举。
 * 决定提醒条件评估时取行情中的哪个数值与 [minValue, maxValue] 区间比较。
 */
export enum ConditionType {
  PRICE = 0,    // 价格区间：当前价落入区间即满足
  PERCENT = 1   // 涨跌幅区间（%）：涨跌幅落入区间即满足
}

/**
 * 条件组合逻辑枚举。
 * 决定同一规则内多个条件之间的组合关系。
 */
export enum LogicType {
  ALL = 0,      // 全部满足：所有条件同时成立才触发
  ANY = 1       // 任一满足：任一条件成立即触发
}

/**
 * 单个提醒条件：特定股票价格（或涨跌幅）达到指定范围。
 *
 * 评估语义：取行情的当前价（ConditionType.PRICE）或涨跌幅
 * （ConditionType.PERCENT），当数值落在 [minValue, maxValue]
 * 闭区间内时视为满足。
 */
export class AlertCondition {
  stockCode: string = '';                        // 目标股票代码（如 600036.SH）
  conditionType: ConditionType = ConditionType.PRICE; // 条件类型（价格/涨跌幅）
  minValue: number = 0;                          // 区间下限（含）
  maxValue: number = 0;                          // 区间上限（含）
}

/**
 * 提醒规则（多个条件的逻辑组合）。
 *
 * 一条规则由 1~5 个 AlertCondition 组成，按 logicType 决定触发方式；
 * 引擎每 60 秒内最多触发一次（冷却），触发后记录 lastFireTime。
 */
export class AlertRule {
  id: string = '';                    // 规则唯一标识（AlertEngine.newId 生成）
  name: string = '';                  // 规则名称（如"跌破止损"）
  logicType: LogicType = LogicType.ALL; // 条件组合逻辑（全部/任一满足）
  enabled: boolean = true;            // 是否启用（停用后不参与评估）
  conditions: AlertCondition[] = [];  // 条件列表（至少 1 个）
  createTime: number = 0;             // 创建时间（毫秒时间戳）
  lastFireTime: number = 0;           // 最近一次触发时间（毫秒时间戳，用于冷却判断）
}

/**
 * 提醒触发历史。
 *
 * 规则命中后由 AlertEngine 生成的记录，用于提醒中心"触发历史"列表展示；
 * 历史上限 30 条，最新的记录排在最前。
 */
export class AlertHistoryItem {
  ruleId: string = '';    // 触发的规则 ID
  ruleName: string = '';  // 规则名称
  stockCode: string = ''; // 首个命中股票的代码（可能为空）
  stockName: string = ''; // 首个命中股票的名称（可能为空）
  message: string = '';   // 触发摘要（如"招商银行 +2.31%"）
  fireTime: number = 0;   // 触发时间（毫秒时间戳）
}
