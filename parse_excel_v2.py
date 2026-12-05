#!/usr/bin/env python3
"""
私教经理数据导出分析脚本 v2（按服务类型拆分统计）

后台更新后，数据导出只有两类表：
1. XposRowData（XPOS 服务数据）—— 一个表内混合「私教答疑 / 私教课程 / 公开课」，靠「服务类型」列区分
2. StoreSupportRowData（门店支持）—— 独立表

本脚本读入一个 xlsx 文件，自动识别表类型，输出该表内的所有板块统计：
- XPOS 表 → 输出 3 个板块（私教答疑 / 私教课程 / 公开课）
- 门店支持表 → 输出 1 个板块（门店支持）

判定口径（与原 parse_excel 二进制一致，已反推验证）：
- 总记录数 = 板块内所有行数
- 有效课程 = 「实际服务时间(分钟)」> 0 的行数
- 总服务时间 = 有效课程的服务时间求和
- 平均课时 = 总服务时间 // 有效课程

输出 JSON：
{
  "success": true,
  "sections": [
    {"type": "私教答疑", "totalRecords": 824, "validCourses": 818, "totalMinutes": 24209, "avgPerCourse": 29},
    ...
  ]
}

用法: parse_excel_v2.py <xlsx_path>
"""

import sys
import json
import warnings

warnings.filterwarnings('ignore')

import openpyxl


def find_col(headers, *keywords):
    """按表头关键词查找列索引（精确优先，其次包含匹配）。"""
    for i, h in enumerate(headers):
        if h and any(str(h).strip() == kw for kw in keywords):
            return i
    for i, h in enumerate(headers):
        if h and any(kw in str(h) for kw in keywords):
            return i
    return None


def parse_section(rows, type_col, time_col, service_type):
    """统计某个服务类型的板块数据。"""
    total = 0
    valid = 0
    minutes = 0
    for r in rows:
        # 类型过滤（若 service_type 为 None 表示不按类型分组，统计全部）
        if service_type is not None:
            v = str(r[type_col]).strip() if type_col < len(r) and r[type_col] else ''
            if v != service_type:
                continue
        total += 1
        t = r[time_col] if time_col < len(r) else None
        ts = str(t).strip() if t is not None else ''
        if ts != '':
            try:
                val = float(ts)
            except ValueError:
                val = 0.0
            if val > 0:
                valid += 1
                minutes += int(val)
    avg = minutes // valid if valid > 0 else 0
    return {
        'type': service_type if service_type is not None else '',
        'totalRecords': total,
        'validCourses': valid,
        'totalMinutes': minutes,
        'avgPerCourse': avg,
    }


def analyze(filepath):
    wb = openpyxl.load_workbook(filepath, data_only=True)
    ws = wb.worksheets[0]
    rows = list(ws.iter_rows(values_only=True))
    wb.close()

    if not rows:
        print(json.dumps({'success': False, 'error': '空表格'}, ensure_ascii=False))
        return

    header = rows[0]
    data = rows[1:]

    type_col = find_col(header, '服务类型')
    time_col = find_col(header, '实际服务时间(分钟)', '实际服务时间')

    if time_col is None:
        print(json.dumps({'success': False, 'error': '未找到「实际服务时间」列'}, ensure_ascii=False))
        return

    sections = []
    if type_col is not None:
        # XPOS 表：按服务类型拆分（顺序按用户期望：私教答疑 → 公开课 → 私教课程）
        for stype in ('私教答疑', '公开课', '私教课程'):
            sections.append(parse_section(data, type_col, time_col, stype))
    else:
        # 门店支持表：整体统计（type 标记为「门店支持」）
        sec = parse_section(data, type_col, time_col, None)
        sec['type'] = '门店支持'
        sections.append(sec)

    print(json.dumps({'success': True, 'sections': sections}, ensure_ascii=False))


if __name__ == '__main__':
    if len(sys.argv) < 2:
        print(json.dumps({'success': False, 'error': '请提供 Excel 文件路径'}, ensure_ascii=False))
        sys.exit(1)
    filepath = sys.argv[1]
    try:
        analyze(filepath)
    except Exception as e:
        print(json.dumps({'success': False, 'error': str(e)}, ensure_ascii=False))
        sys.exit(1)
