/**
 * @file AlertRuleEditPage.ets
 * @description 提醒规则新建/编辑页（@Entry）。支持多条件编辑：
 * 每个条件由目标股票（经选股页回传换股）、条件类型（价格区间/
 * 涨跌幅%）、上下限数值组成；规则级配置含名称与满足逻辑
 * （全部满足/任一满足）。保存前逐条校验数值合法性与上下限关系。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { AlertCondition, AlertRule, ConditionType, LogicType } from '../model/AlertRule';
import { AlertEngine } from '../service/AlertEngine';
import { StockDirectoryService } from '../service/StockDirectoryService';

/**
 * 规则编辑页路由参数：编辑时传 ruleId（空串为新建），
 * 从K线页进入时传 presetStockCode 预置条件股票。
 */
export class AlertRuleEditParams {
  readonly ruleId: string;
  readonly presetStockCode: string;

  /**
   * @param ruleId         规则 ID（空串表示新建）
   * @param presetStockCode 预置股票代码（新建时填入首个条件）
   */
  constructor(ruleId: string, presetStockCode: string) {
    this.ruleId = ruleId;
    this.presetStockCode = presetStockCode;
  }
}

/**
 * 可编辑条件（草稿态，输入框文本与结构分开，避免输入时重建丢焦点）。
 * minText/maxText 保存原始输入文本，保存时统一解析为数值校验。
 */
class EditableCondition {
  /** 条件唯一标识（列表键与选股回传定位） */
  readonly cid: string;
  /** 目标股票代码 */
  stockCode: string;
  /** 条件类型（价格区间 / 涨跌幅%） */
  conditionType: ConditionType;
  /** 下限输入文本 */
  minText: string;
  /** 上限输入文本 */
  maxText: string;

  /**
   * @param cid           条件唯一标识
   * @param stockCode     目标股票代码
   * @param conditionType 条件类型
   * @param minText       下限输入文本
   * @param maxText       上限输入文本
   */
  constructor(cid: string, stockCode: string, conditionType: ConditionType, minText: string, maxText: string) {
    this.cid = cid;
    this.stockCode = stockCode;
    this.conditionType = conditionType;
    this.minText = minText;
    this.maxText = maxText;
  }
}

/**
 * 提醒规则编辑页：多条件（价格区间/涨跌幅区间）+ 全部/任一满足。
 *
 * 换股流程：点击"换股票"记录 pickerCid 后进入选股页，选股页将
 * 选中代码写入 AppStorage 'alertStockPickResult'，本页 @Watch
 * 监听变化后替换对应条件的股票。
 */
@Entry
@Component
struct AlertRuleEditPage {
  /** 规则 ID（空串为新建） */
  @State ruleId: string = '';
  /** 规则名称 */
  @State ruleName: string = '';
  /** 满足逻辑（全部/任一） */
  @State logicType: LogicType = LogicType.ALL;
  /** 条件草稿列表 */
  @State conditions: EditableCondition[] = [];
  // 选股页回传：pickerCid 记录正在换股的条件
  @State pickerCid: string = '';
  /** 选股页回传的股票代码（AppStorage 双向绑定） */
  @StorageLink('alertStockPickResult') @Watch('onPickResultChange') pickResult: string = '';

  /**
   * 页面挂载：解析路由参数。编辑模式（ruleId 非空）加载既有规则；
   * 否则按预置代码（缺省 '600036.SH'）创建默认单条件草稿
   * （涨跌幅 -2%~2%，规则名"价格提醒"）。
   */
  aboutToAppear(): void {
    const params = this.getUIContext().getRouter().getParams() as AlertRuleEditParams;
    let ruleId = '';
    let presetCode = '';
    // 参数逐字段校验，防止非法类型进入草稿
    if (params !== undefined && params !== null) {
      if (typeof params.ruleId === 'string') {
        ruleId = params.ruleId;
      }
      if (typeof params.presetStockCode === 'string') {
        presetCode = params.presetStockCode;
      }
    }
    this.ruleId = ruleId;
    // 编辑模式：加载既有规则到草稿
    if (ruleId.length > 0) {
      const rule = AlertEngine.getInstance().getRule(ruleId);
      if (rule !== null) {
        this.ruleName = rule.name;
        this.logicType = rule.logicType;
        const conds: EditableCondition[] = [];
        for (let i = 0; i < rule.conditions.length; i++) {
          const c = rule.conditions[i];
          conds.push(new EditableCondition('c' + i, c.stockCode, c.conditionType,
            c.minValue.toString(), c.maxValue.toString()));
        }
        if (conds.length > 0) {
          this.conditions = conds;
        }
      }
    }
    // 新建模式（或编辑加载失败）：初始化默认单条件草稿
    if (this.conditions.length === 0) {
      const code = presetCode.length > 0 ? presetCode : '600036.SH';
      this.ruleName = '价格提醒';
      const conds: EditableCondition[] = [];
      conds.push(new EditableCondition('c0', code, ConditionType.PERCENT, '-2', '2'));
      this.conditions = conds;
    }
  }

  /**
   * 选股页回传结果：替换正在编辑条件的股票。
   * 消费后清空 pickResult 防止重复触发。
   */
  private onPickResultChange(): void {
    if (this.pickResult.length === 0) {
      return;
    }
    const code = this.pickResult;
    this.pickResult = '';
    if (this.pickerCid.length > 0) {
      this.changeConditionStock(this.pickerCid, code);
      this.pickerCid = '';
    }
  }

  /**
   * 生成新条件唯一标识：'c' + 时间戳36进制 + 3位随机数36进制。
   *
   * @returns 唯一 cid
   */
  private nextCid(): string {
    return 'c' + Date.now().toString(36) + Math.floor(Math.random() * 1000).toString(36);
  }

  /**
   * 页面标题（编辑提醒/新建提醒）。
   *
   * @returns 标题文本
   */
  private titleText(): string {
    return this.ruleId.length > 0 ? '编辑提醒' : '新建提醒';
  }

  /**
   * 是否处于编辑模式。
   *
   * @returns 编辑模式返回 true
   */
  private isEditing(): boolean {
    return this.ruleId.length > 0;
  }

  /**
   * 添加条件（上限 5 个，超出弹提示）；新条件默认价格区间、留空数值。
   */
  private addCondition(): void {
    if (this.conditions.length >= 5) {
      this.getUIContext().showAlertDialog({ message: '最多添加5个条件' });
      return;
    }
    // 以拷贝数组方式追加，触发 @State 刷新
    const list = this.conditions.slice(0);
    list.push(new EditableCondition(this.nextCid(), '600036.SH', ConditionType.PRICE, '', ''));
    this.conditions = list;
  }

  /**
   * 删除指定条件（至少保留一个，不足弹提示）。
   *
   * @param cid 条件唯一标识
   */
  private removeCondition(cid: string): void {
    if (this.conditions.length <= 1) {
      this.getUIContext().showAlertDialog({ message: '至少保留一个条件' });
      return;
    }
    // 过滤重建数组完成删除
    const list: EditableCondition[] = [];
    for (let i = 0; i < this.conditions.length; i++) {
      if (this.conditions[i].cid !== cid) {
        list.push(this.conditions[i]);
      }
    }
    this.conditions = list;
  }

  /**
   * 替换指定条件的目标股票。
   *
   * @param cid  条件唯一标识
   * @param code 新股票代码
   */
  private changeConditionStock(cid: string, code: string): void {
    for (let i = 0; i < this.conditions.length; i++) {
      if (this.conditions[i].cid === cid) {
        this.conditions[i].stockCode = code;
      }
    }
    this.conditions = this.conditions.slice(0);
  }

  /**
   * 切换指定条件的类型（价格区间/涨跌幅%）。
   *
   * @param cid 条件唯一标识
   * @param t   新条件类型
   */
  private changeConditionType(cid: string, t: ConditionType): void {
    for (let i = 0; i < this.conditions.length; i++) {
      if (this.conditions[i].cid === cid) {
        this.conditions[i].conditionType = t;
      }
    }
    this.conditions = this.conditions.slice(0);
  }

  /**
   * 更新指定条件的下限输入文本（不触发数组重建，避免输入丢焦点）。
   *
   * @param cid  条件唯一标识
   * @param text 新文本
   */
  private changeMinText(cid: string, text: string): void {
    for (let i = 0; i < this.conditions.length; i++) {
      if (this.conditions[i].cid === cid) {
        this.conditions[i].minText = text;
      }
    }
  }

  /**
   * 更新指定条件的上限输入文本（不触发数组重建，避免输入丢焦点）。
   *
   * @param cid  条件唯一标识
   * @param text 新文本
   */
  private changeMaxText(cid: string, text: string): void {
    for (let i = 0; i < this.conditions.length; i++) {
      if (this.conditions[i].cid === cid) {
        this.conditions[i].maxText = text;
      }
    }
  }

  /**
   * 股票显示文本：目录名称 + 代码。
   *
   * @param code 股票代码
   * @returns 如 '招商银行 600036.SH'
   */
  private stockValueText(code: string): string {
    const name = StockDirectoryService.getInstance().nameOf(code);
    return name.length > 0 ? name + ' ' + code : code;
  }

  /**
   * 打开选股页为指定条件换股（记录 pickerCid 供回传定位）。
   *
   * @param cid 条件唯一标识
   */
  private openStockPicker(cid: string): void {
    this.pickerCid = cid;
    this.getUIContext().getRouter().pushUrl({
      url: 'pages/AlertStockPickPage'
    }).catch(() => {
    });
  }

  /**
   * 条件类型下拉选项（价格区间 / 涨跌幅%）。
   *
   * @returns Select 选项列表
   */
  private typeOptions(): SelectOption[] {
    const list: SelectOption[] = [];
    list.push({ value: '价格区间' });
    list.push({ value: '涨跌幅%' });
    return list;
  }

  /**
   * 条件类型对应的下拉选中下标（PERCENT 为 1，PRICE 为 0）。
   *
   * @param t 条件类型
   * @returns 选中下标
   */
  private typeSelectedIndex(t: ConditionType): number {
    return t === ConditionType.PERCENT ? 1 : 0;
  }

  /**
   * 条件类型对应的下拉显示文本。
   *
   * @param t 条件类型
   * @returns 显示文本
   */
  private typeValueText(t: ConditionType): string {
    return t === ConditionType.PERCENT ? '涨跌幅%' : '价格区间';
  }

  /**
   * 满足逻辑切换文本色（选中主题蓝，未选中灰）。
   *
   * @param t 逻辑类型
   * @returns 十六进制颜色字符串
   */
  private logicColor(t: LogicType): string {
    return this.logicType === t ? '#2A5CAA' : '#888888';
  }

  /**
   * 满足逻辑切换背景色（选中浅蓝，未选中白）。
   *
   * @param t 逻辑类型
   * @returns 十六进制颜色字符串
   */
  private logicBg(t: LogicType): string {
    return this.logicType === t ? '#EBF0FA' : '#FFFFFF';
  }

  /**
   * 保存规则：校验名称非空、条件非空、逐条数值合法（可解析且下限
   * 不大于上限），编辑模式保留既有启停/创建时间/触发时间等元数据；
   * 保存成功后返回上一页。
   */
  private saveRule(): void {
    // 名称校验
    const name = this.ruleName.trim();
    if (name.length === 0) {
      this.getUIContext().showAlertDialog({ message: '请输入规则名称' });
      return;
    }
    if (this.conditions.length === 0) {
      this.getUIContext().showAlertDialog({ message: '请至少添加一个条件' });
      return;
    }
    // 逐条件解析校验并组装
    const conds: AlertCondition[] = [];
    for (let i = 0; i < this.conditions.length; i++) {
      const ec = this.conditions[i];
      const min = Number.parseFloat(ec.minText);
      const max = Number.parseFloat(ec.maxText);
      // 数值必须可解析
      if (Number.isNaN(min) || Number.isNaN(max)) {
        this.getUIContext().showAlertDialog({ message: '第' + (i + 1) + '个条件数值无效，请输入数字' });
        return;
      }
      // 上下限顺序校验
      if (min > max) {
        this.getUIContext().showAlertDialog({ message: '第' + (i + 1) + '个条件下限不能大于上限' });
        return;
      }
      const c = new AlertCondition();
      c.stockCode = ec.stockCode;
      c.conditionType = ec.conditionType;
      c.minValue = min;
      c.maxValue = max;
      conds.push(c);
    }
    // 组装规则（新建默认启用）
    const rule = new AlertRule();
    rule.id = this.ruleId;
    rule.name = name;
    rule.logicType = this.logicType;
    rule.enabled = true;
    // 编辑模式：保留既有规则的元数据（启停/创建/触发时间）
    const existing = AlertEngine.getInstance().getRule(this.ruleId);
    if (existing !== null) {
      rule.enabled = existing.enabled;
      rule.createTime = existing.createTime;
      rule.lastFireTime = existing.lastFireTime;
    }
    rule.conditions = conds;
    AlertEngine.getInstance().saveRule(rule);
    this.getUIContext().getRouter().back();
  }

  /**
   * 删除规则（二次确认弹窗），删除后返回上一页。
   */
  private confirmDeleteRule(): void {
    this.getUIContext().showAlertDialog({
      message: '确认删除该规则？',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          AlertEngine.getInstance().deleteRule(this.ruleId);
          this.getUIContext().getRouter().back();
        }
      }
    });
  }

  /**
   * 返回上一页（放弃修改）。
   */
  private goBack(): void {
    this.getUIContext().getRouter().back();
  }

  /**
   * 页面骨架：返回栏 → 名称输入 → 满足逻辑切换 → 条件列表 →
   * 删除入口（仅编辑模式）。
   */
  build() {
    Column() {
      // 顶部返回栏：返回键 + 标题 + 保存入口
      Row() {
        Text('<')
          .fontSize(24)
          .fontColor('#222222')
          .padding({ left: 4, right: 12, top: 6, bottom: 6 })
          .onClick(() => {
            this.goBack();
          })
        Text(this.titleText())
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor('#222222')
        Blank()
        Text('保存')
          .fontSize(14)
          .fontColor('#2A5CAA')
          .padding({ left: 12, right: 4, top: 6, bottom: 6 })
          .onClick(() => {
            this.saveRule();
          })
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 6 })

      Scroll() {
        Column() {
          // 规则名称输入行
          Row() {
            Text('规则名称')
              .fontSize(13)
              .fontColor('#666666')
              .width(64)
            TextInput({ placeholder: '如：跌破止损', text: this.ruleName })
              .layoutWeight(1)
              .height(40)
              .fontSize(14)
              .backgroundColor(Color.White)
              .onChange((value: string) => {
                this.ruleName = value;
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 12 })

          // 满足逻辑切换：全部满足 / 任一满足
          Row() {
            Text('满足逻辑')
              .fontSize(13)
              .fontColor('#666666')
              .width(64)
            Row({ space: 8 }) {
              Text('全部满足')
                .fontSize(13)
                .fontColor(this.logicColor(LogicType.ALL))
                .backgroundColor(this.logicBg(LogicType.ALL))
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .borderRadius(14)
                .onClick(() => {
                  this.logicType = LogicType.ALL;
                })
              Text('任一满足')
                .fontSize(13)
                .fontColor(this.logicColor(LogicType.ANY))
                .backgroundColor(this.logicBg(LogicType.ANY))
                .padding({ left: 14, right: 14, top: 6, bottom: 6 })
                .borderRadius(14)
                .onClick(() => {
                  this.logicType = LogicType.ANY;
                })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14 })

          // 触发条件区标题 + 添加入口
          Row() {
            Text('触发条件')
              .fontSize(13)
              .fontColor('#666666')
            Blank()
            Text('+ 添加条件')
              .fontSize(13)
              .fontColor('#2A5CAA')
              .onClick(() => {
                this.addCondition();
              })
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 16, bottom: 6 })

          // 条件卡片：股票行（换股票+类型下拉）+ 数值行（下限~上限+删除）
          ForEach(this.conditions, (ec: EditableCondition) => {
            Column() {
              Row({ space: 8 }) {
                // 目标股票（点击进入选股页换股）
                Text(this.stockValueText(ec.stockCode))
                  .fontSize(13)
                  .fontColor('#333333')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)
                  .height(40)
                  .onClick(() => {
                    this.openStockPicker(ec.cid);
                  })
                Text('换股票')
                  .fontSize(12)
                  .fontColor('#2A5CAA')
                  .padding({ left: 4, right: 4, top: 6, bottom: 6 })
                  .onClick(() => {
                    this.openStockPicker(ec.cid);
                  })
                // 条件类型下拉
                Select(this.typeOptions())
                  .selected(this.typeSelectedIndex(ec.conditionType))
                  .value(this.typeValueText(ec.conditionType))
                  .fontColor('#333333')
                  .font({ size: 13 })
                  .width(110)
                  .onSelect((index: number) => {
                    if (index === 1) {
                      this.changeConditionType(ec.cid, ConditionType.PERCENT);
                    } else {
                      this.changeConditionType(ec.cid, ConditionType.PRICE);
                    }
                  })
              }
              .width('100%')

              // 数值区间输入 + 条件删除
              Row({ space: 8 }) {
                TextInput({ placeholder: '下限', text: ec.minText })
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .backgroundColor(Color.White)
                  .onChange((value: string) => {
                    this.changeMinText(ec.cid, value);
                  })
                Text('~')
                  .fontSize(13)
                  .fontColor('#999999')
                TextInput({ placeholder: '上限', text: ec.maxText })
                  .layoutWeight(1)
                  .height(38)
                  .fontSize(13)
                  .backgroundColor(Color.White)
                  .onChange((value: string) => {
                    this.changeMaxText(ec.cid, value);
                  })
                Text('删除')
                  .fontSize(12)
                  .fontColor('#E64340')
                  .padding({ left: 4, right: 4, top: 8, bottom: 8 })
                  .onClick(() => {
                    this.removeCondition(ec.cid);
                  })
              }
              .width('100%')
              .margin({ top: 8 })
            }
            .width('100%')
            .padding(12)
            .borderRadius(10)
            .backgroundColor(Color.White)
            .margin({ bottom: 10 })
          }, (ec: EditableCondition) => ec.cid + '|' + ec.stockCode + '|' + ec.conditionType)

          // 删除该规则（仅编辑模式显示，二次确认）
          if (this.isEditing()) {
            Text('删除该规则')
              .fontSize(14)
              .fontColor('#E64340')
              .textAlign(TextAlign.Center)
              .width('90%')
              .height(42)
              .backgroundColor(Color.White)
              .borderRadius(8)
              .margin({ top: 10, bottom: 20 })
              .onClick(() => {
                this.confirmDeleteRule();
              })
          }
        }
        .width('100%')
      }
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F5F6F8')
  }
}
