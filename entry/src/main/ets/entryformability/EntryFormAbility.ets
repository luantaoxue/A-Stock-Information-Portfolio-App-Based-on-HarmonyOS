/**
 * @file EntryFormAbility.ets
 * @description 桌面卡片 FormExtensionAbility。运行于独立卡片进程，
 * 负责卡片的添加/更新/尺寸变化/移除等生命周期回调：登记卡片
 * （WidgetService 持久化）、返回初始绑定数据、尺寸变化时同步刷新，
 * 以及系统整点/定时调度触发 onUpdateForm 时的主动推送。
 * @author 鸿股通开发团队
 * @date 2026-11-28
 */

import { FormExtensionAbility, formBindingData, formInfo } from '@kit.FormKit';
import { Want } from '@kit.AbilityKit';
import { AppServices } from '../service/AppServices';
import { WidgetService } from '../service/WidgetService';

/**
 * 桌面卡片 FormExtensionAbility：登记卡片并返回初始数据，
 * 尺寸变化时同步刷新。
 */
export default class EntryFormAbility extends FormExtensionAbility {
  /**
   * FormDimension 枚举值 → 尺寸字符串（WidgetService 存储用）。
   *
   * @param dim 尺寸枚举值
   * @returns '2*2' | '2*4' | '4*4'
   */
  private static dimensionName(dim: number): string {
    if (dim === formInfo.FormDimension.Dimension_2_4) {
      return '2*4';
    }
    if (dim === formInfo.FormDimension.Dimension_4_4) {
      return '4*4';
    }
    return '2*2';
  }

  /**
   * 添加卡片：解析 Want 中卡片 ID/名称/股票代码/尺寸并登记到
   * WidgetService，生成初始绑定数据返回给卡片渲染。
   * 未指定股票代码时默认 '600036.SH'。
   *
   * @param want 携带卡片参数的 Want
   * @returns 卡片初始绑定数据
   */
  onAddForm(want: Want): formBindingData.FormBindingData {
    // 卡片进程独立于主进程，需在本进程内初始化服务
    AppServices.init(this.context);
    let formId = '';
    let formName = '';
    let stockCode = '';
    let dimension = '2*2';
    const params = want.parameters;
    if (params !== undefined) {
      // 卡片唯一标识
      const fid = params[formInfo.FormParam.IDENTITY_KEY];
      if (typeof fid === 'string') {
        formId = fid;
      }
      // 卡片名称（区分 StockWidgetCard / WatchlistWidgetCard）
      const fname = params[formInfo.FormParam.NAME_KEY];
      if (typeof fname === 'string') {
        formName = fname;
      }
      // 业务参数：股票代码
      const code = params['stockCode'];
      if (typeof code === 'string' && code.length > 0) {
        stockCode = code;
      }
      // 尺寸枚举（可能为 number 或 string 两种形态）
      const dim = params[formInfo.FormParam.DIMENSION_KEY];
      if (typeof dim === 'number') {
        dimension = EntryFormAbility.dimensionName(dim);
      } else if (typeof dim === 'string' && dim.length > 0) {
        dimension = EntryFormAbility.dimensionName(Number(dim));
      }
    }
    // 默认展示股票：600036.SH 招商银行
    if (stockCode.length === 0) {
      stockCode = '600036.SH';
    }
    // 登记卡片并构建初始数据
    WidgetService.getInstance().registerCard(formId, formName, stockCode, dimension);
    const data = WidgetService.getInstance().buildCardData(formName, stockCode, dimension);
    return formBindingData.createFormBindingData(data);
  }

  /**
   * 系统调度更新（整点刷新等）：主动推送全部卡片数据。
   *
   * @param formId 卡片 ID
   */
  onUpdateForm(formId: string): void {
    WidgetService.getInstance().pushAllCards().catch(() => {
    });
  }

  /**
   * 卡片大小变化（用户拖拽调整尺寸）：更新登记尺寸并推送该卡片。
   *
   * @param formId       卡片 ID
   * @param newDimension 新尺寸枚举
   * @param newRect      新矩形区域
   */
  onSizeChanged(formId: string, newDimension: formInfo.FormDimension, newRect: formInfo.Rect): void {
    WidgetService.getInstance().updateCardDimension(formId, EntryFormAbility.dimensionName(newDimension));
    WidgetService.getInstance().pushCard(formId).catch(() => {
    });
  }

  /**
   * 移除卡片：从 WidgetService 注销登记。
   *
   * @param formId 卡片 ID
   */
  onRemoveForm(formId: string): void {
    WidgetService.getInstance().unregisterCard(formId);
  }

  /**
   * 临时卡片转正式卡片：刷新全部卡片数据。
   *
   * @param formId 卡片 ID
   */
  onCastToNormalForm(formId: string): void {
    WidgetService.getInstance().pushAllCards().catch(() => {
    });
  }
}
