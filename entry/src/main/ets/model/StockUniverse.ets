/**
 * @file StockUniverse.ets
 * @description 内置股票与指数基础定义全集，是应用离线兜底能力的基石：
 * 四大指数固定参与行情轮询与首页横幅展示；全集（指数 + 12 只股票）
 * 作为 MockDataService 模拟行情的数据底座与 StockDirectoryService
 * 无缓存时的播种数据。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

/**
 * 股票/指数基础定义。
 *
 * 描述单只证券的静态属性：代码、名称、是否指数、基准价（昨收）与
 * 模拟波动率。模拟数据源依据这些属性进行确定性随机游走。
 *
 * @example
 * ```ts
 * const def = new StockDef('600036.SH', '招商银行', false, 38.56, 0.0021);
 * ```
 */
export class StockDef {
  readonly code: string;        // 代码（如 600036.SH）
  readonly name: string;        // 名称（如 招商银行）
  readonly isIndex: boolean;    // 是否为指数
  readonly basePrice: number;   // 基准价（昨收，模拟数据的锚定价格）
  readonly volatility: number;  // 模拟波动率（每步最大变动比例）

  /**
   * 构造证券定义。
   *
   * @param code       证券代码（带市场后缀，如 600036.SH）
   * @param name       证券名称
   * @param isIndex    是否为指数
   * @param basePrice  基准价（昨收价）
   * @param volatility 模拟波动率（每个模拟步长的最大变动比例，如 0.0021 表示 0.21%）
   */
  constructor(code: string, name: string, isIndex: boolean, basePrice: number, volatility: number) {
    this.code = code;
    this.name = name;
    this.isIndex = isIndex;
    this.basePrice = basePrice;
    this.volatility = volatility;
  }
}

/**
 * 支持的指数与股票定义。
 *
 * 提供四大指数（INDEXES）与内置全集（ALL）两张静态表，以及按代码的
 * 查询、判定辅助方法。所有静态表在类加载时初始化，进程内只读共享。
 */
export class StockUniverse {
  /** 四大指数（首页横幅/桌面卡片/行情轮询固定包含；声明须在 ALL 之前） */
  static readonly INDEXES: StockDef[] = [
    new StockDef('000001.SH', '上证指数', true, 3380.12, 0.0011),
    new StockDef('399001.SZ', '深证成指', true, 10450.36, 0.0014),
    new StockDef('399006.SZ', '创业板指', true, 2150.78, 0.0018),
    new StockDef('000688.SH', '科创50', true, 985.62, 0.0020)
  ];

  /** 内置股票与指数全集（离线兜底/mock 数据源；= 指数 + 12 只股票） */
  static readonly ALL: StockDef[] = StockUniverse.INDEXES.concat([
    new StockDef('600036.SH', '招商银行', false, 38.56, 0.0021),
    new StockDef('600519.SH', '贵州茅台', false, 1523.00, 0.0016),
    new StockDef('601318.SH', '中国平安', false, 52.30, 0.0020),
    new StockDef('000858.SZ', '五粮液', false, 128.45, 0.0022),
    new StockDef('300750.SZ', '宁德时代', false, 186.20, 0.0028),
    new StockDef('002594.SZ', '比亚迪', false, 245.60, 0.0026),
    new StockDef('600030.SH', '中信证券', false, 26.18, 0.0024),
    new StockDef('601899.SH', '紫金矿业', false, 17.85, 0.0025),
    new StockDef('000333.SZ', '美的集团', false, 68.90, 0.0019),
    new StockDef('600900.SH', '长江电力', false, 28.42, 0.0012),
    new StockDef('688981.SH', '中芯国际', false, 88.66, 0.0030),
    new StockDef('601398.SH', '工商银行', false, 6.12, 0.0014)
  ]);

  /**
   * 判断代码是否为四大指数之一。
   * 仅比对 INDEXES 中登记的代码，全集之外的代码一律返回 false。
   *
   * @param code 证券代码（如 000001.SH）
   * @returns 是四大指数之一返回 true；否则返回 false
   */
  static isIndexCode(code: string): boolean {
    for (let i = 0; i < StockUniverse.INDEXES.length; i++) {
      if (StockUniverse.INDEXES[i].code === code) {
        return true;
      }
    }
    return false;
  }

  /**
   * 按代码查找内置定义。
   *
   * @param code 证券代码（如 600036.SH）
   * @returns 命中返回对应 StockDef；未收录返回 null
   */
  static findByCode(code: string): StockDef | null {
    for (let i = 0; i < StockUniverse.ALL.length; i++) {
      if (StockUniverse.ALL[i].code === code) {
        return StockUniverse.ALL[i];
      }
    }
    return null;
  }

  /**
   * 计算代码在全集 ALL 中的索引位置。
   *
   * @param code 证券代码
   * @returns 命中返回下标（0 起）；未收录返回 -1
   */
  static indexOfCode(code: string): number {
    for (let i = 0; i < StockUniverse.ALL.length; i++) {
      if (StockUniverse.ALL[i].code === code) {
        return i;
      }
    }
    return -1;
  }
}
