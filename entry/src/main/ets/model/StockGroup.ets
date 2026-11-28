/**
 * @file StockGroup.ets
 * @description 自选股分组模型与组内统计工具。StockGroup 描述一个自选分组；
 * GroupStatsResult / GroupStats 提供组内行情的聚合统计能力，
 * 供首页"分组"页签、分组详情页与分组管理页的对比条展示。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from './StockQuote';

/**
 * 自选股分组。
 *
 * 一个分组包含若干股票代码（有序、可重复跨组），由 GroupService
 * 负责增删改与持久化。首页"自选"页签按分组切换展示行情列表。
 *
 * @example
 * ```ts
 * const group = new StockGroup();
 * group.id = 'g1';
 * group.name = '我的持仓';
 * group.stockCodes = ['600036.SH', '601318.SH'];
 * const copy = group.copy();
 * ```
 */
export class StockGroup {
  id: string = '';                  // 分组唯一标识（GroupService.newId 生成）
  name: string = '';                // 分组名称（如"我的持仓"）
  stockCodes: string[] = [];        // 成员股票代码列表（保持加入顺序）
  createTime: number = 0;           // 创建时间（毫秒时间戳）

  /**
   * 深拷贝当前分组（成员数组亦拷贝，避免外部修改影响内部状态）。
   *
   * @returns 与当前实例字段一致的新 StockGroup 实例
   */
  copy(): StockGroup {
    const g = new StockGroup();
    g.id = this.id;
    g.name = this.name;
    g.stockCodes = this.stockCodes.slice(0);
    g.createTime = this.createTime;
    return g;
  }
}

/**
 * 组内统计结果。
 *
 * GroupStats.compute 对一组行情快照聚合后的输出：涨跌家数、平均涨跌幅、
 * 极值、平均股价与总成交量等，直接驱动各分组统计卡片的展示。
 */
export class GroupStatsResult {
  count: number = 0;            // 股票数量
  upCount: number = 0;          // 上涨家数
  downCount: number = 0;        // 下跌家数
  flatCount: number = 0;        // 平盘家数
  avgChangePercent: number = 0; // 平均涨跌幅（%）
  maxChangePercent: number = 0; // 最大涨幅（%）
  minChangePercent: number = 0; // 最小涨幅（%）
  avgPrice: number = 0;         // 平均股价
  totalVolume: number = 0;      // 总成交量（手）
}

/**
 * 组内/组间统计工具。
 *
 * 无状态静态工具类，对任意一组行情快照计算 GroupStatsResult；
 * 同一份数据可重复计算，结果一致。
 */
export class GroupStats {
  /**
   * 计算一组行情的统计结果。
   * 空数组返回全零结果；否则一次遍历完成涨跌家数、极值、均值与总量的聚合。
   *
   * @param quotes 参与统计的行情快照列表（通常为某分组的全部成员行情）
   * @returns 聚合统计结果；入参为空时 count 为 0，其余字段为默认值
   * @example
   * ```ts
   * const stats = GroupStats.compute(quotes);
   * console.info(stats.avgChangePercent.toFixed(2));
   * ```
   */
  static compute(quotes: StockQuote[]): GroupStatsResult {
    const r = new GroupStatsResult();
    r.count = quotes.length;
    if (quotes.length === 0) {
      return r;
    }
    // 以首元素初始化极值，保证后续比较基准正确
    r.maxChangePercent = quotes[0].changePercent;
    r.minChangePercent = quotes[0].changePercent;
    let changeSum = 0;
    let priceSum = 0;
    for (let i = 0; i < quotes.length; i++) {
      const q = quotes[i];
      changeSum += q.changePercent;
      priceSum += q.currentPrice;
      r.totalVolume += q.volume;
      if (q.changePercent > 0) {
        r.upCount++;
      } else if (q.changePercent < 0) {
        r.downCount++;
      } else {
        r.flatCount++;
      }
      if (q.changePercent > r.maxChangePercent) {
        r.maxChangePercent = q.changePercent;
      }
      if (q.changePercent < r.minChangePercent) {
        r.minChangePercent = q.changePercent;
      }
    }
    r.avgChangePercent = changeSum / quotes.length;
    r.avgPrice = priceSum / quotes.length;
    return r;
  }
}
