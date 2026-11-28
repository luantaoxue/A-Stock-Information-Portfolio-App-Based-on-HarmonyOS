/**
 * @file GroupService.ets
 * @description 自选股分组服务（单例）。负责分组的增删改与重命名、
 * 分组成员（股票代码）的添加与移除、跨分组的自选关系查询，
 * 以及基于 preferences 的持久化与变更订阅通知。
 * 首次加载（或持久化数据为空）时自动创建两个默认分组。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { StockGroup } from '../model/StockGroup';

/** 持久化 JSON 中的单个分组原始结构 */
interface GroupRaw {
  id?: string;
  name?: string;
  stockCodes?: string[];
  createTime?: number;
}

/**
 * 自选股分组服务：增删改分组、成员维护、持久化（preferences）。
 *
 * 持久化：preferences('stock_store')，键 groups，以 JSON 字符串存储；
 * 解析失败或数据为空时降级为内置默认分组（我的持仓 / 科技成长）。
 * 对外返回的分组一律为深拷贝（StockGroup.copy），防止外部修改内存态。
 */
export class GroupService {
  private static instance: GroupService | null = null;
  private prefs: preferences.Preferences | null = null; // 持久化存储（未初始化时为 null）
  private groups: StockGroup[] = [];                    // 全部分组（内存态）
  private listeners: (() => void)[] = [];               // 分组变更订阅者

  /**
   * 获取单例。
   *
   * @returns GroupService 全局唯一实例
   */
  static getInstance(): GroupService {
    if (GroupService.instance === null) {
      GroupService.instance = new GroupService();
    }
    return GroupService.instance;
  }

  /**
   * 初始化并加载持久化数据（幂等；存储异常时降级为默认分组）。
   * 读取 preferences('stock_store') 的 groups 键并解析；无论解析结果
   * 如何，只要最终分组列表为空（首次启动或数据损坏）即创建默认分组。
   *
   * @param context 应用上下文（用于创建 preferences 实例）
   */
  ensureLoaded(context: common.Context): void {
    if (this.prefs !== null) {
      return;
    }
    try {
      const options: preferences.Options = { name: 'stock_store' };
      this.prefs = preferences.getPreferencesSync(context, options);
      const stored = this.prefs.getSync('groups', '');
      if (typeof stored === 'string' && stored.length > 0) {
        this.groups = GroupService.parseGroups(stored);
      }
    } catch (err) {
      // 存储异常时降级：内存态保持为空，随后走默认分组逻辑
    }
    // 首次启动（或持久化数据解析为空）时初始化默认分组并落盘
    if (this.groups.length === 0) {
      this.groups = GroupService.createDefaultGroups();
      this.saveGroups();
    }
  }

  /**
   * 获取全部分组（深拷贝）。
   *
   * @returns 分组列表副本
   */
  getGroups(): StockGroup[] {
    const result: StockGroup[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      result.push(this.groups[i].copy());
    }
    return result;
  }

  /**
   * 按 id 查找分组。
   *
   * @param id 分组 ID
   * @returns 分组副本；未找到返回 null
   */
  getGroup(id: string): StockGroup | null {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === id) {
        return this.groups[i].copy();
      }
    }
    return null;
  }

  /**
   * 新建分组（名称去首尾空白后不能为空），返回新分组。
   *
   * @param name 分组名称
   * @returns 新分组副本；名称为空返回 null
   */
  createGroup(name: string): StockGroup | null {
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return null;
    }
    const g = new StockGroup();
    g.id = GroupService.newId();
    g.name = trimmed;
    g.createTime = Date.now();
    this.groups.push(g);
    this.saveGroups();
    this.notifyChanged();
    return g.copy();
  }

  /**
   * 重命名分组。
   *
   * @param id   分组 ID
   * @param name 新名称（去首尾空白后不能为空）
   * @returns 成功返回 true；名称非法或分组不存在返回 false
   */
  renameGroup(id: string, name: string): boolean {
    const trimmed = name.trim();
    if (trimmed.length === 0) {
      return false;
    }
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === id) {
        this.groups[i].name = trimmed;
        this.saveGroups();
        this.notifyChanged();
        return true;
      }
    }
    return false;
  }

  /**
   * 删除分组。
   *
   * @param id 分组 ID
   */
  deleteGroup(id: string): void {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === id) {
        this.groups.splice(i, 1);
        this.saveGroups();
        this.notifyChanged();
        return;
      }
    }
  }

  /**
   * 向分组添加成员代码。
   *
   * @param groupId 分组 ID
   * @param code    股票代码
   * @returns 添加成功返回 true；代码已存在或分组不存在返回 false
   */
  addStock(groupId: string, code: string): boolean {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === groupId) {
        // 去重：同一分组内不允许重复代码
        if (this.groups[i].stockCodes.indexOf(code) >= 0) {
          return false;
        }
        this.groups[i].stockCodes.push(code);
        this.saveGroups();
        this.notifyChanged();
        return true;
      }
    }
    return false;
  }

  /**
   * 从分组移除成员代码（分组或代码不存在时静默返回）。
   *
   * @param groupId 分组 ID
   * @param code    股票代码
   */
  removeStock(groupId: string, code: string): void {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].id === groupId) {
        const idx = this.groups[i].stockCodes.indexOf(code);
        if (idx >= 0) {
          this.groups[i].stockCodes.splice(idx, 1);
          this.saveGroups();
          this.notifyChanged();
        }
        return;
      }
    }
  }

  /**
   * 判断股票是否已被任一分组自选。
   *
   * @param code 股票代码
   * @returns 已被自选返回 true
   */
  isWatched(code: string): boolean {
    for (let i = 0; i < this.groups.length; i++) {
      if (this.groups[i].stockCodes.indexOf(code) >= 0) {
        return true;
      }
    }
    return false;
  }

  /**
   * 从所有分组中移除该股票（取消自选），返回是否有移除。
   *
   * @param code 股票代码
   * @returns 任一分组发生移除返回 true
   */
  removeFromAll(code: string): boolean {
    let removed = false;
    for (let i = 0; i < this.groups.length; i++) {
      const idx = this.groups[i].stockCodes.indexOf(code);
      if (idx >= 0) {
        this.groups[i].stockCodes.splice(idx, 1);
        removed = true;
      }
    }
    if (removed) {
      this.saveGroups();
      this.notifyChanged();
    }
    return removed;
  }

  /**
   * 汇总全部自选代码（按分组顺序遍历并去重合并）。
   * 该结果作为 QuoteService 轮询集合与页面渲染的数据来源之一。
   *
   * @returns 去重后的自选代码列表
   */
  watchedCodes(): string[] {
    const result: string[] = [];
    for (let i = 0; i < this.groups.length; i++) {
      const codes = this.groups[i].stockCodes;
      for (let j = 0; j < codes.length; j++) {
        if (result.indexOf(codes[j]) < 0) {
          result.push(codes[j]);
        }
      }
    }
    return result;
  }

  /**
   * 订阅分组变更（增删改、成员变化时触发）。
   *
   * @param listener 变更回调（无参）
   */
  subscribe(listener: () => void): void {
    this.listeners.push(listener);
  }

  /**
   * 取消订阅。
   *
   * @param listener 待移除的回调
   */
  unsubscribe(listener: () => void): void {
    const idx = this.listeners.indexOf(listener);
    if (idx >= 0) {
      this.listeners.splice(idx, 1);
    }
  }

  /**
   * 通知全部订阅者（分组数据发生变更时调用）。
   */
  private notifyChanged(): void {
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i]();
    }
  }

  /**
   * 分组列表序列化并落盘（put + flush，失败静默）。
   */
  private saveGroups(): void {
    const prefs = this.prefs;
    if (prefs === null) {
      return;
    }
    prefs.put('groups', JSON.stringify(this.groups)).then(() => {
      return prefs.flush();
    }).catch(() => {
    });
  }

  /**
   * 解析持久化的分组 JSON。
   * 逐字段校验类型并回退默认值；仅保留 id 与 name 均非空的分组，
   * 成员数组中仅收录字符串类型的元素。
   *
   * @param text JSON 文本
   * @returns 解析出的分组列表（非法文本返回空数组）
   */
  private static parseGroups(text: string): StockGroup[] {
    try {
      const raw = JSON.parse(text) as GroupRaw[];
      if (!Array.isArray(raw)) {
        return [];
      }
      const result: StockGroup[] = [];
      for (let i = 0; i < raw.length; i++) {
        const r = raw[i];
        if (r === null || typeof r !== 'object') {
          continue;
        }
        const g = new StockGroup();
        g.id = typeof r.id === 'string' ? r.id : '';
        g.name = typeof r.name === 'string' ? r.name : '';
        g.createTime = typeof r.createTime === 'number' ? r.createTime : 0;
        if (Array.isArray(r.stockCodes)) {
          for (let j = 0; j < r.stockCodes.length; j++) {
            if (typeof r.stockCodes[j] === 'string') {
              g.stockCodes.push(r.stockCodes[j]);
            }
          }
        }
        // id 与 name 均有效才收录该分组
        if (g.id.length > 0 && g.name.length > 0) {
          result.push(g);
        }
      }
      return result;
    } catch (err) {
      return [];
    }
  }

  /**
   * 创建内置默认分组：我的持仓（5 只权重股）与科技成长（4 只成长股）。
   * 仅在首次启动（无持久化数据）时生成并落盘。
   *
   * @returns 默认分组列表
   */
  private static createDefaultGroups(): StockGroup[] {
    const g1 = new StockGroup();
    g1.id = GroupService.newId();
    g1.name = '我的持仓';
    g1.stockCodes = ['600036.SH', '601318.SH', '600900.SH', '601398.SH', '600030.SH'];
    g1.createTime = Date.now();
    const g2 = new StockGroup();
    g2.id = GroupService.newId();
    g2.name = '科技成长';
    g2.stockCodes = ['300750.SZ', '002594.SZ', '688981.SH', '000333.SZ'];
    g2.createTime = Date.now();
    return [g1, g2];
  }

  /**
   * 生成分组唯一 ID：'g' + 时间戳36进制 + 5位随机数36进制。
   *
   * @returns 唯一 ID 字符串
   */
  static newId(): string {
    return 'g' + Date.now().toString(36) + Math.floor(Math.random() * 100000).toString(36);
  }
}
