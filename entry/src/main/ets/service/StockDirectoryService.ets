/**
 * @file StockDirectoryService.ets
 * @description 全 A 股证券目录服务（单例）。维护"代码 → 名称"的完整
 * 目录：服务器 /stocks 清单 + 本地文件缓存（24 小时过期）+ 关键字搜索。
 * 首次启动本地无缓存时先用内置全集（4 大指数 + 12 只股票）播种，
 * 保证搜索立即可用；后台拉取成功后替换为全量清单并落盘。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { fileIo } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { DirectoryEntry } from '../model/DirectoryEntry';
import { StockUniverse } from '../model/StockUniverse';
import { MarketApiService } from './MarketApiService';

/** 目录缓存文件（JSON）的顶层结构 */
interface DirectoryFile {
  version?: number;       // 缓存格式版本号（不匹配则废弃）
  fetchTime?: number;     // 上次成功拉取服务器的时间戳（0 表示从未拉取）
  entries?: DirectoryEntry[]; // 目录条目列表
}

/**
 * 全 A 股目录服务：服务器 /stocks 清单 + 本地文件缓存（24小时）+ 搜索。
 * 首次启动本地无缓存时用内置 16 只播种，后台拉取成功后替换为全量清单。
 *
 * 缓存文件：{filesDir}/stock_directory.json（version=1），加载时校验
 * 版本与条目有效性；超过 24 小时（或从未拉取成功）时在后台静默刷新。
 */
export class StockDirectoryService {
  private static instance: StockDirectoryService | null = null;
  private static readonly DOMAIN: number = 0x0203;                   // hilog 日志域
  private static readonly TAG: string = 'StockDirectory';            // hilog 标签
  private static readonly FILE_NAME: string = 'stock_directory.json'; // 缓存文件名
  private static readonly FILE_VERSION: number = 1;                  // 缓存格式版本
  private static readonly STALE_MS: number = 24 * 3600 * 1000;       // 缓存过期阈值（24h）
  private context: common.Context | null = null; // 应用上下文（定位 filesDir）
  private entries: DirectoryEntry[] = [];        // 目录条目（内存态）
  private fetchTime: number = 0;                 // 上次成功拉取时间戳（0=从未）
  private loaded: boolean = false;               // 初始化标志（幂等保护）
  private refreshing: boolean = false;           // 后台刷新进行中标志（防重入）
  private listeners: (() => void)[] = [];        // 目录变更订阅者

  /**
   * 获取单例。
   *
   * @returns StockDirectoryService 全局唯一实例
   */
  static getInstance(): StockDirectoryService {
    if (StockDirectoryService.instance === null) {
      StockDirectoryService.instance = new StockDirectoryService();
    }
    return StockDirectoryService.instance;
  }

  /**
   * 初始化（幂等）：同步加载文件缓存；无缓存时用内置全集播种，
   * 随后触发一次后台刷新检查（过期才真正拉取）。
   *
   * @param context 应用上下文（用于定位缓存文件与网络请求）
   */
  ensureLoaded(context: common.Context): void {
    if (this.loaded) {
      return;
    }
    this.loaded = true;
    this.context = context;
    this.loadFromFile();
    // 本地无可用缓存：以内置全集（指数+12只股票）播种，保证搜索可用
    if (this.entries.length === 0) {
      this.seedFromUniverse();
    }
    hilog.info(StockDirectoryService.DOMAIN, StockDirectoryService.TAG,
      'directory %{public}d stocks loaded', this.entries.length);
    this.refreshIfStale();
  }

  /**
   * 目录条目数量。
   *
   * @returns 当前内存中的目录条目数
   */
  count(): number {
    return this.entries.length;
  }

  /**
   * 按代码取名称。
   *
   * @param code 股票/指数代码
   * @returns 对应名称；未知代码返回空串
   */
  nameOf(code: string): string {
    for (let i = 0; i < this.entries.length; i++) {
      if (this.entries[i].code === code) {
        return this.entries[i].name;
      }
    }
    return '';
  }

  /**
   * 关键字搜索：代码前缀优先、名称包含次之，最多返回 limit 条。
   * 关键字为空时返回前 limit 条（首屏默认列表）；匹配时忽略大小写。
   * 结果排序：代码前缀命中在前，名称包含命中在后。
   *
   * @param keyword 关键字（代码前缀或名称片段）
   * @param limit   返回条数上限
   * @returns 匹配的目录条目列表
   */
  search(keyword: string, limit: number): DirectoryEntry[] {
    if (limit <= 0) {
      return [];
    }
    const kw = keyword.trim().toLowerCase();
    if (kw.length === 0) {
      // 空关键字：直接返回前 limit 条作为默认展示
      return this.entries.slice(0, limit);
    }
    const byCode: DirectoryEntry[] = []; // 代码前缀命中（优先展示）
    const byName: DirectoryEntry[] = []; // 名称包含命中
    for (let i = 0; i < this.entries.length; i++) {
      const e = this.entries[i];
      if (byCode.length >= limit) {
        break; // 代码命中已满，无需继续扫描
      }
      if (e.code.toLowerCase().indexOf(kw) === 0) {
        byCode.push(e); // 前缀匹配（indexOf===0）
      } else if (e.name.toLowerCase().indexOf(kw) >= 0) {
        byName.push(e); // 名称包含匹配
      }
    }
    // 代码命中在前、名称命中在后，合并裁剪到 limit
    const result: DirectoryEntry[] = [];
    for (let i = 0; i < byCode.length && result.length < limit; i++) {
      result.push(byCode[i]);
    }
    for (let i = 0; i < byName.length && result.length < limit; i++) {
      result.push(byName[i]);
    }
    return result;
  }

  /**
   * 超过 24 小时（或从未拉取成功）时后台刷新目录。
   * 刷新进行中（refreshing）或数据未过期时直接返回；拉取失败保留
   * 现有目录不覆盖，成功后应用清单、落盘并通知订阅者。
   */
  refreshIfStale(): void {
    if (!this.loaded || this.refreshing) {
      return;
    }
    // 上次拉取成功且未过期：跳过（fetchTime=0 视为已过期，必刷）
    if (this.fetchTime > 0 && Date.now() - this.fetchTime < StockDirectoryService.STALE_MS) {
      return;
    }
    this.refreshing = true;
    MarketApiService.fetchStockList().then((rows: DirectoryEntry[]) => {
      this.refreshing = false;
      if (rows.length === 0) {
        return; // 拉取失败保留现有目录
      }
      this.applyEntries(rows);
      this.fetchTime = Date.now();
      this.saveToFile();
      this.notifyChanged();
      hilog.info(StockDirectoryService.DOMAIN, StockDirectoryService.TAG,
        'directory %{public}d stocks refreshed', this.entries.length);
    }).catch(() => {
      this.refreshing = false;
    });
  }

  /**
   * 订阅目录变更（后台刷新替换清单时触发）。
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
   * 应用服务器清单：合并四大指数（服务器清单仅含股票），按代码排序。
   * 服务器返回的指数行情仍在 StockUniverse.INDEXES 中维护，为保证
   * 指数可被搜索到，此处将缺失的指数条目补齐进目录。
   *
   * @param rows 服务器返回的目录条目列表
   */
  private applyEntries(rows: DirectoryEntry[]): void {
    const list: DirectoryEntry[] = [];
    for (let i = 0; i < rows.length; i++) {
      const e = new DirectoryEntry();
      e.code = rows[i].code;
      e.name = rows[i].name;
      list.push(e);
    }
    // 合并四大指数：清单缺失时补入
    for (let i = 0; i < StockUniverse.INDEXES.length; i++) {
      const def = StockUniverse.INDEXES[i];
      if (StockDirectoryService.indexOfCode(list, def.code) < 0) {
        const e = new DirectoryEntry();
        e.code = def.code;
        e.name = def.name;
        list.push(e);
      }
    }
    // 按代码升序排序，保证搜索结果顺序稳定
    list.sort((a: DirectoryEntry, b: DirectoryEntry): number => {
      return a.code < b.code ? -1 : (a.code > b.code ? 1 : 0);
    });
    this.entries = list;
  }

  /**
   * 无本地缓存时用内置全集播种（指数 + 12 只股票）。
   * fetchTime 置 0 表示"从未从服务器拉取"，随后的
   * refreshIfStale 会将其视为过期并立即触发后台刷新。
   */
  private seedFromUniverse(): void {
    const list: DirectoryEntry[] = [];
    for (let i = 0; i < StockUniverse.ALL.length; i++) {
      const def = StockUniverse.ALL[i];
      const e = new DirectoryEntry();
      e.code = def.code;
      e.name = def.name;
      list.push(e);
    }
    this.entries = list;
    this.fetchTime = 0;
  }

  /**
   * 缓存文件完整路径（{filesDir}/stock_directory.json）。
   *
   * @returns 文件路径；上下文未初始化时返回空串
   */
  private filePath(): string {
    const ctx = this.context;
    return ctx !== null ? ctx.filesDir + '/' + StockDirectoryService.FILE_NAME : '';
  }

  /**
   * 同步读取缓存文件并解析。
   * 校验版本号必须匹配、条目数组非空，且逐条要求 code 与 name 均为
   * 非空字符串；任一校验失败均保持内存态不变（降级为空目录）。
   * 文件不存在或读取异常时记录警告日志。
   */
  private loadFromFile(): void {
    const path = this.filePath();
    if (path.length === 0) {
      return;
    }
    try {
      const text = fileIo.readTextSync(path);
      const payload = JSON.parse(text) as DirectoryFile;
      // 版本不匹配：视为旧格式缓存，废弃不用
      if (payload === null || typeof payload !== 'object' || payload.version !== StockDirectoryService.FILE_VERSION) {
        return;
      }
      const rows = payload.entries;
      if (rows === undefined || !Array.isArray(rows) || rows.length === 0) {
        return;
      }
      const list: DirectoryEntry[] = [];
      for (let i = 0; i < rows.length; i++) {
        const r = rows[i];
        if (r === null || typeof r !== 'object') {
          continue;
        }
        // code 与 name 均必须为非空字符串，否则丢弃该条
        if (typeof r.code !== 'string' || r.code.length === 0) {
          continue;
        }
        if (typeof r.name !== 'string' || r.name.length === 0) {
          continue;
        }
        const e = new DirectoryEntry();
        e.code = r.code;
        e.name = r.name;
        list.push(e);
      }
      if (list.length === 0) {
        return;
      }
      this.entries = list;
      this.fetchTime = typeof payload.fetchTime === 'number' && payload.fetchTime > 0 ? payload.fetchTime : 0;
    } catch (err) {
      // 文件不存在（首次启动）或读取失败：记录警告并保持空目录
      const e = err as BusinessError;
      hilog.warn(StockDirectoryService.DOMAIN, StockDirectoryService.TAG,
        'load directory file failed: %{public}s', e.message);
    }
  }

  /**
   * 将当前目录序列化写入缓存文件（覆盖写）。
   * 写入 version / fetchTime / entries 三字段；失败时记录警告，
   * 不影响内存态。
   */
  private saveToFile(): void {
    const path = this.filePath();
    if (path.length === 0) {
      return;
    }
    const payload: DirectoryFile = {
      version: StockDirectoryService.FILE_VERSION,
      fetchTime: this.fetchTime,
      entries: this.entries
    };
    try {
      // TRUC 模式覆盖旧文件，保证缓存与内存态一致
      const file = fileIo.openSync(path,
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(file.fd, JSON.stringify(payload));
      fileIo.closeSync(file);
    } catch (err) {
      const e = err as BusinessError;
      hilog.warn(StockDirectoryService.DOMAIN, StockDirectoryService.TAG,
        'save directory file failed: %{public}s', e.message);
    }
  }

  /**
   * 在列表中按代码查找下标。
   *
   * @param list 目录条目列表
   * @param code 股票代码
   * @returns 命中下标；未找到返回 -1
   */
  private static indexOfCode(list: DirectoryEntry[], code: string): number {
    for (let i = 0; i < list.length; i++) {
      if (list[i].code === code) {
        return i;
      }
    }
    return -1;
  }

  /**
   * 通知全部订阅者（目录数据发生变更时调用）。
   */
  private notifyChanged(): void {
    for (let i = 0; i < this.listeners.length; i++) {
      this.listeners[i]();
    }
  }
}
