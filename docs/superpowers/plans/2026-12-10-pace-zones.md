# 个性化配速区间 Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** 按已确认的三套配速模型（五区压缩 Friel / 同表对照储备 / Friel 七区）替换固定秒/公里草稿，并与 `HeartRateZoneMethod` 联动。

**Architecture:** `PaceZoneMath` 读同一 `HeartRateZoneProfile.method` + FTPa 锚点，产出 `[ZoneBand]`；详情/运动中配速卡与现有 `ZoneDwell.shares` 复用。

**Tech Stack:** Swift / SwiftUI；依赖心率区间 Shared 已合入。

## Global Constraints

- Spec: `docs/superpowers/specs/2026-12-10-pace-zones-design.md`
- **Blocked:** 勿在心率区间 PR 未合入（或未提供可引用的 `HeartRateZoneMethod` / Profile / Store）前改生产配速路径。
- FTPa = 测 thr 平均配速，否则半马均配 × 0.97
- 五区 %FTPa：≥129 / 114–129 / 106–113 / 99–105 / &lt;99
- 七区 %FTPa：≥129 / 114–129 / 106–113 / 99–105 / 97–100 / 90–96 / &lt;90
- 夹具：半马 6'06" → FTPa 5'55"；边界见 design 表
- 不另做配速算法选择器；跟随心率 `method`

## Status

- [x] 产品算法确认（本会话）
- [ ] 心率区间合入 main（或实现分支可依赖）
- [ ] 编写细任务并开工（合入后把 Task 拆成 TDD 步骤）

## File map（开工时细化）

| File | Role |
| --- | --- |
| Create `codes/ios/Shared/PaceZoneMath.swift` | bands(method, ftpa) |
| Extend profile/store | FTPa 自动/手动锚点 |
| Modify `DetailView` / `LiveWorkoutView` / `ZoneScale.pace` | 动态 bands |
| Create `codes/ios/pace-zone-check/main.swift` | 夹具单测 |
| Modify design system note | 配速分界由 FTPa 生成 |

## Tasks（合入心率后展开）

### Task 0: Unblock gate

- [ ] Confirm `HeartRateZoneMethod` / `HeartRateZoneProfile` / store API on main (or integration branch)
- [ ] Expand this plan into bite-sized TDD tasks (profile FTPa anchor, math, UI, live/detail wiring, check)
- [ ] Branch `cursor/pace-zones-impl-db9a` from updated main

### Task 1+: （展开后填写）

占位：合入后按 design「影响面」拆 Task，每任务含 failing check → 实现 → commit。
