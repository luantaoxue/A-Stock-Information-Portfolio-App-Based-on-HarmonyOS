/**
 * @file AlertStockPickPage.ets
 * @description 提醒条件选股页（@Entry）。在全 A 股目录中搜索
 * （名称或代码，300ms 防抖），列表实时展示现价与涨跌幅；点选后
 * 将代码写入 AppStorage('alertStockPickResult') 供
 * AlertRuleEditPage 的 @StorageLink 监听回传，随后返回上一页。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { StockQuote } from '../model/StockQuote';
import { DirectoryEntry } from '../model/DirectoryEntry';
import { QuoteService } from '../service/QuoteService';
import { StockDirectoryService } from '../service/StockDirectoryService';
import { FormatUtil } from '../utils/FormatUtil';

/**
 * 选择结果行（行情快照拷贝，驱动重绘）。
 * 将行情数据转为展示字符串快照，行数据不变时避免无意义重绘。
 */
class PickRow {
  /** 股票代码 */
  code: string = '';
  /** 股票名称 */
  name: string = '';
  /** 现价文本（无行情时 '--'） */
  price: string = '--';
  /** 涨跌幅文本（无行情时 '--'） */
  pct: string = '--';
  /** 涨跌方向颜色 */
  color: string = '#999999';
}

/**
 * 提醒条件选股页：搜索全A股目录，点选后经 AppStorage
 * ('alertStockPickResult') 回传并返回。
 *
 * 行情联动：搜索结果前 50 只代码经 setPreviewCodes 注入
 * QuoteService 轮询集合（预览机制），行情刷新回调重建行数据。
 */
@Entry
@Component
struct AlertStockPickPage {
  /** 搜索结果上限 */
  static readonly RESULT_LIMIT: number = 100;
  /** 搜索防抖时长（ms） */
  static readonly SEARCH_DEBOUNCE_MS: number = 300;
  /** 搜索关键字 */
  @State keyword: string = '';
  /** 展示行数据（快照） */
  @State rows: PickRow[] = [];
  /** 目录搜索结果（原始条目） */
  private results: DirectoryEntry[] = [];
  /** 搜索防抖定时器句柄 */
  private searchDebounce: number = -1;
  /** 行情刷新回调（重建行快照） */
  private quoteListener = (quotes: StockQuote[]): void => {
    this.rebuildRows();
  };

  /**
   * 页面挂载：执行首屏搜索（空关键字返回目录前 100 条）并订阅行情。
   */
  aboutToAppear(): void {
    this.runSearch();
    QuoteService.getInstance().addListener(this.quoteListener);
  }

  /**
   * 页面卸载：清理未触发的防抖定时器并注销行情订阅。
   */
  aboutToDisappear(): void {
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
      this.searchDebounce = -1;
    }
    QuoteService.getInstance().removeListener(this.quoteListener);
  }

  /**
   * 关键字变化处理：更新关键字并重启 300ms 防抖定时器，
   * 停止输入后触发一次目录搜索。
   *
   * @param value 最新输入文本
   */
  private onKeywordChange(value: string): void {
    this.keyword = value;
    // 重置防抖：新输入使旧定时器失效
    if (this.searchDebounce >= 0) {
      clearTimeout(this.searchDebounce);
    }
    this.searchDebounce = setTimeout(() => {
      this.searchDebounce = -1;
      this.runSearch();
    }, AlertStockPickPage.SEARCH_DEBOUNCE_MS);
  }

  /**
   * 执行目录搜索并重建展示行；将结果前 50 只代码注入
   * QuoteService 预览集合，使列表行情随轮询更新。
   */
  private runSearch(): void {
    this.results = StockDirectoryService.getInstance().search(this.keyword, AlertStockPickPage.RESULT_LIMIT);
    this.rebuildRows();
    // 前 50 只进入轮询预览集合（PREVIEW_CAP 上限）
    const codes: string[] = [];
    for (let i = 0; i < this.results.length && codes.length < 50; i++) {
      codes.push(this.results[i].code);
    }
    QuoteService.getInstance().setPreviewCodes(codes);
  }

  /**
   * 重建展示行快照：从 QuoteService 取每只行情并转为展示字符串，
   * 涨跌方向着色（涨红/跌绿/平灰，无行情灰）。
   */
  private rebuildRows(): void {
    const list: PickRow[] = [];
    for (let i = 0; i < this.results.length; i++) {
      const e = this.results[i];
      const row = new PickRow();
      row.code = e.code;
      row.name = e.name;
      const q = QuoteService.getInstance().getQuote(e.code);
      if (q !== null) {
        row.price = q.currentPrice.toFixed(2);
        row.pct = FormatUtil.signedPercent(q.changePercent);
        // 涨跌方向着色
        if (q.changePercent > 0) {
          row.color = '#E64340';
        } else if (q.changePercent < 0) {
          row.color = '#0A9C56';
        } else {
          row.color = '#666666';
        }
      }
      list.push(row);
    }
    this.rows = list;
  }

  /**
   * 选中股票：写入 AppStorage 供 AlertRuleEditPage 的 @StorageLink
   * 监听，然后返回。
   *
   * @param code 选中的股票代码
   */
  private pick(code: string): void {
    AppStorage.setOrCreate('alertStockPickResult', code);
    this.getUIContext().getRouter().back();
  }

  /**
   * 返回上一页（放弃选择）。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * 页面骨架：返回栏 → 搜索框 → 结果列表（空态提示）。
   */
  build() {
    Column() {
      // 顶部返回栏
      Row() {
        Text('<')
          .fontSize(24)
          .fontColor('#222222')
          .padding({ left: 4, right: 12, top: 6, bottom: 6 })
          .onClick(() => {
            this.goBack();
          })
        Text('选择股票')
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6 })

      // 搜索框（防抖触发目录搜索）
      Row() {
        Search({ placeholder: '搜索名称或代码（全A股）' })
          .layoutWeight(1)
          .height(40)
          .onChange((value: string) => {
            this.onKeywordChange(value);
          })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 10 })

      if (this.rows.length === 0) {
        // 空态：无匹配结果
        Column() {
          Text('无匹配结果')
            .fontSize(14)
            .fontColor('#999999')
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      } else {
        // 结果列表：名称/代码 + 现价/涨跌幅 + 选它按钮（整行可点选）
        List({ space: 8 }) {
          ForEach(this.rows, (row: PickRow) => {
            ListItem() {
              Row() {
                Column() {
                  Text(row.name)
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#222222')
                  Text(row.code)
                    .fontSize(11)
                    .fontColor('#999999')
                    .margin({ top: 2 })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Text(row.price)
                  .fontSize(14)
                  .fontColor(row.color)
                Text(row.pct)
                  .fontSize(12)
                  .fontColor(row.color)
                  .width(64)
                  .textAlign(TextAlign.End)
                  .margin({ left: 8 })

                Text('选它')
                  .fontSize(13)
                  .fontColor(Color.White)
                  .backgroundColor('#2A5CAA')
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .margin({ left: 12 })
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 10, bottom: 10 })
              .borderRadius(8)
              .backgroundColor(Color.White)
              .alignItems(VerticalAlign.Center)
              .onClick(() => {
                this.pick(row.code);
              })
            }
          }, (row: PickRow) => row.code + '|' + row.price + '|' + row.pct)
        }
        .layoutWeight(1)
        .width('100%')
        .padding({ left: 12, right: 12, top: 10 })
        .scrollBar(BarState.Off)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
