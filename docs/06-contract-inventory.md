---
schema_version: 1
document_type: contract_inventory
project_name: "Innocence"
read_before: docs/07-dataflow-and-module-map.md
evidence_policy:
  source_types:
    - controller
    - frontend_call
  source_code_proves_old_behavior_not_runtime_contract: true
  sample_policy:
    redacted: true
    forbidden:
      - token
      - cookie
      - real_name
      - identity_document
      - bank_account
      - real_amount
      - email_address
common_request_context:
  base_url: "本地http://localhost:8080；生产https://85.189.40.87/api/app/v1/（v1.3.0联网构建显式注入，管理端仅SSH隧道）"
  authentication_method: "Authorization: Bearer {accessToken}"
  user_context_header: "X-User-Id（仅服务端从 token 解析，不作为请求入参）"
  request_trace: "0149：业务ApiClient产生UUID X-Request-ID；后端校验/重建并以响应头和公共requestId回传。年度写入可带X-Client-Entity-ID，日志仅接受合法UUID作关联；均不授予身份/权限。非法路径参数和不可读JSON返回400/1001。0150已部署并完成生产HTTPS核对。"
external_model_discovery:
  specification: "docs/planning/Innocence-AI智能助手B方案实施与契约.md 第13节；DEC-0052/0093"
  request: "客户端直连用户指定服务GET {apiBase}/models，Bearer模型Key；同origin有限/v1回退，不新增Innocence业务接口"
  response: "data数组中的严格id及可选name，经ChatModelCatalog映射；空列表/缺id拒绝，真实供应商待验"
  connection: "选择模型后无工具/业务数据的简短Chat Completions或Responses验证；成功才保存最终协议/端点至原加密仓储"
  evidence: "168项Flutter全量含loopback HTTP与布局负向用例；身份/取消/失败不保存覆盖，真实服务及工具能力单独核验"
endpoints:
  - id: U-PLAN-ORDER
    method: PUT
    path: "/api/app/v1/plans/reorder"
    specification: "docs/development/计划手动排序.md；today/annual/subtasks完整ID集合与版本校验，单事务只更新顺序，Bearer用户隔离；三端共享契约"
    evidence_status: production_https_ordering_isolation_and_three_platform_reads_verified_0163
  - id: U-ONLINE-RELEASE
    method: "GET/POST"
    path: "/api/admin/v1/releases；/{id}/publish；/{id}/withdraw"
    specification: "docs/development/在线更新与绑定番茄.md；multipart metadata+file，管理员授权，原子持久化草稿与审计"
    evidence_status: live_https_admin_publish_withdraw_auth_full_download_range_verified_0154
  - id: U-ONLINE-UPDATE
    method: GET
    path: "/api/app/v1/updates/latest；/{id}；/{id}/download"
    specification: "docs/development/在线更新与绑定番茄.md；认证账号与设备平台约束，整数build比较，完整性校验，内部下载支持Range"
    evidence_status: live_https_admin_publish_withdraw_auth_full_download_range_verified_0154
  - id: U-AUTH-LOGIN-CODE
    method: POST
    path: "/api/app/v1/auth/email/send-login-code"
    specification: "docs/development/后台注册控制与用户删除.md 登录验证码账号校验；2026-11-01用户要求发送前拦截未注册账号"
    source_behavior: "JSON {email}；先查询邮箱认证记录，不存在404/4004/没有该账号，不调用SMTP或Redis；注册开关不限制已有账号；成功仍返回cooldownSeconds=60/expireSeconds=600"
    failures: "缺少/非法邮箱400/1001；未知账号404/4004；发送冷却429/1002；邮件失败500/9000；不返回账号资料"
    evidence_status: service_mockmvc_104_checks_isolated_mysql_redis_smtp_http_and_production_https_verified_0147
  - id: UAI-01
    method: POST
    path: "/api/app/v1/assistant/proposals"
    specification: "docs/planning/Innocence-AI智能助手B方案实施与契约.md 第6节"
    source_behavior: "生成提案；clientRequestId幂等；不写业务计划"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_live_model_pending
  - id: UAI-02
    method: GET
    path: "/api/app/v1/assistant/requests/{clientRequestId}"
    specification: "B专档第6节；仅当前账号；生成超时后查询结果"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_live_model_pending
  - id: UAI-03
    method: POST
    path: "/api/app/v1/assistant/proposals/{proposalId}/validate"
    specification: "B专档第6节；修改产生新修订；返回冲突与可执行差异"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_live_model_pending
  - id: UAI-04
    method: POST
    path: "/api/app/v1/assistant/proposals/{proposalId}/execute"
    specification: "B专档第6–7节；operationId为executionId；身份/授权/单日修订/幂等/原子事务"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_live_model_pending
  - id: UAI-05
    method: GET
    path: "/api/app/v1/assistant/executions/{executionId}"
    specification: "B专档第6节；返回真实执行记录，结果不明时查询，不重新写入"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_live_model_pending
  - id: UAI-06
    method: POST
    path: "/api/app/v1/assistant/executions/{executionId}/undo"
    specification: "B专档第6–7节；版本一致与未开始专注时补偿；撤销产生新修订，不覆盖后续修改"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_live_model_pending
  - id: UAI-07
    method: POST
    path: "/api/app/v1/assistant/client-proposals"
    specification: "B专档第12节；客户端模型提案经严格字段/日期/半小时/共享单日修订校验；当前Bearer身份；不得传owner或完成状态"
    source_behavior: "只存提案，不调用模型或写业务；同clientRequestId同载荷复用、异载荷409；后续validate/execute用preview_apply"
    evidence_status: implemented_mysql_and_protocol_fixture_verified_full_login_http_pending
  - id: U01
    method: POST
    path: "/api/app/v1/auth/email/register"
    source_behavior: "邮箱注册（接口草案 4.1）"
    evidence_status: pending
    trigger: "P01 认证收尾时以真实请求回放核对"
  - id: U02
    method: POST
    path: "/api/app/v1/auth/login/password"
    source_behavior: "邮箱+密码登录（接口草案 4.1）"
    evidence_status: pending
    trigger: "P01 认证收尾时以真实请求回放核对"
  - id: U03
    method: POST
    path: "/api/app/v1/focus/session/start"
    source_behavior: "开始学习时段（接口草案 4.8）"
    evidence_status: pending
    trigger: "P02 定时收尾时以真实请求回放核对"
  - id: U24
    method: POST
    path: "/api/app/v1/focus/session/pause"
    source_behavior: "暂停当前用户的活动专注；冻结有效学习时长、剩余时间和番茄阶段，不把暂停时段计入学习统计"
    success: "返回 active=true、paused=true 的当前专注快照；服务端保存 pausedAt 与累计暂停秒数"
    failures: "未认证返回 401；没有活动专注或当前已暂停返回 404/400；只允许操作 token 所属用户的数据"
    evidence_status: client_server_implemented_unit_verified_http_pending
    trigger: "2026-09-10 已完成服务端当前用户状态校验、Flutter 在线/离线持久化和 3 项服务单测；真实 HTTP 回放待补"
  - id: U25
    method: POST
    path: "/api/app/v1/focus/session/resume"
    source_behavior: "继续当前用户已暂停的专注；按本次暂停时长顺延计划结束时间，保持剩余专注时长不变"
    success: "返回 active=true、paused=false 的当前专注快照；累计暂停秒数只增不减"
    failures: "未认证返回 401；没有已暂停专注或状态不匹配返回 404/400；只允许操作 token 所属用户的数据"
    evidence_status: client_server_implemented_unit_verified_http_pending
    trigger: "2026-09-10 已完成顺延结束时间、累计暂停秒数、Flutter 在线/离线恢复和服务单测；真实 HTTP 回放待补"
  - id: U26
    method: POST
    path: "/api/app/v1/focus/session/pomodoro"
    source_behavior: "在当前专注分页绑定、调整或解除番茄；配置改变从有效秒数锚点开始新学习阶段，保留总计时、暂停与完成基数；相同配置不重置"
    success: "sessionId与bindPomodoro必填；绑定时学习1–1440/休息0–1440分钟，返回完整FocusSession及兼容新增pomodoroElapsedOffsetSeconds/pomodoroCompletedBaseCount"
    failures: "未认证401；字段缺失或时长非法400；其他用户/陈旧session404，过期或状态变化400；token确定用户"
    evidence_status: client_server_implemented_fixture_verified_live_http_pending
    trigger: "2026-10-12全平台分页与本机事务/原生通知；联网需先迁移数据库再部署，真实HTTP另验；详见docs/development/专注页番茄分页与通知.md"
  - id: U04
    method: POST
    path: "/api/app/v1/check-in/submit"
    source_behavior: "手动签到（接口草案 4.9）"
    evidence_status: implementation_matched_sample_pending
    trigger: "P02 签到收尾时以真实请求回放核对"
  - id: U05
    method: GET
    path: "/api/app/v1/stats/trend"
    source_behavior: "趋势图数据 7d/30d（接口草案 4.11）"
    evidence_status: pending
    trigger: "P04 统计完善时以真实请求回放核对"
  - id: U06
    method: GET
    path: "/api/app/v1/home/overview"
    source_behavior: "首页聚合（接口草案 4.14）"
    evidence_status: pending
    trigger: "P02 首页重建时以真实请求回放核对"
  - id: U07
    method: POST
    path: "/api/app/v1/auth/password/reset"
    source_behavior: "邮箱验证码重置密码（接口草案 4.1）"
    evidence_status: implementation_matched_sample_pending
    trigger: "P01 认证收尾时以脱敏请求回放核对"
  - id: U08
    method: POST
    path: "/api/app/v1/auth/password/send-reset-code"
    source_behavior: "发送找回密码验证码（接口草案 4.1）"
    evidence_status: implementation_matched_sample_pending
    trigger: "P01 认证收尾时以脱敏请求回放核对"
  - id: U09
    method: GET
    path: "/api/app/v1/account/blacklist"
    source_behavior: "获取当前用户黑名单（接口草案 4.1）"
    evidence_status: http_replay_verified
    trigger: "2026-08-10 已以合成用户完成空/非空黑名单真实 HTTP 回放"
  - id: U10
    method: DELETE
    path: "/api/app/v1/account/blacklist/{targetUserId}"
    source_behavior: "解除当前用户的黑名单关系（接口草案 4.1）"
    evidence_status: http_replay_verified
    trigger: "2026-08-10 已完成所属用户解除与跨租户身份不匹配拒绝真实 HTTP 回放"
  - id: U11
    method: GET
    path: "/api/app/v1/account/sessions/current"
    source_behavior: "读取当前设备会话状态（接口草案 4.1）"
    evidence_status: http_replay_verified
    trigger: "2026-08-10 已完成手机与电脑并存、同槽桌面替换及旧会话拒绝真实 HTTP 回放"
  - id: U12
    method: POST
    path: "/api/app/v1/account/blacklist/{targetUserId}"
    source_behavior: "将目标用户加入当前用户黑名单（接口草案 4.1）"
    evidence_status: http_replay_verified
    trigger: "2026-08-10 已完成正常、本人、重复拉黑和跨租户身份不匹配真实 HTTP 回放"
  - id: U13
    method: POST
    path: "/api/app/v1/account/avatar/upload"
    source_behavior: "上传当前用户头像；服务端生成文件名并回写 avatarUrl（接口草案 4.1）"
    request: "multipart/form-data，字段 file；image/jpeg 或 image/png；最大 5 MiB"
    success: "HTTP 200，data.avatarUrl 为 public-path 下的相对 URL"
    failures: "缺失/超限/类型不支持/无效图片返回 HTTP 400 + code=1000；会话失效返回 HTTP 401 + code=2000；存储失败返回 HTTP 500 + code=9000"
    evidence_status: server_http_and_client_toolchain_verified_runtime_picker_pending
    trigger: "2026-08-10 已完成服务端正常/负向 HTTP 回放、Flutter pub get/analyze/test 与 Windows Release 构建；真实文件选择和 DPI 实机验收待补"
  - id: U14
    method: POST
    path: "/api/app/v1/sync/import-preview"
    source_behavior: "登录后提交仅含类型、数量、日期范围和修订摘要的本机 manifest，由服务端返回当前账号对比预览；确认前不得上传业务正文"
    request: "localProfileId + pendingOperationCount + dailyPlanDates + 按类型计数；不含 payload 正文"
    success: "返回 token 所属目标账号、待导入数、云端日期冲突数与冲突日期"
    evidence_status: client_server_implemented_unit_verified_http_pending
    trigger: "2026-09-09 已完成客户端 manifest、服务端当前账号解析与冲突预检；Flutter/Maven 全量回归通过，真实 HTTP 回放待补"
  - id: U15
    method: POST
    path: "/api/app/v1/sync/import"
    source_behavior: "用户确认目标账号后，按 operationId/clientEntityId 幂等导入离线实体并逐项返回 accepted/rejected/conflict"
    request: "localProfileId + targetUserNo + conflictStrategy(keep_server|overwrite) + 最多 500 条 typed outbox operation"
    success: "按日模板→日计划→年度区间→专注→备忘录→签到意图顺序逐项事务导入；只有 accepted 在本机标记 synced，原始本地业务数据不删除"
    failures: "目标账号不匹配整体 HTTP 403；单项非法/缺绑定返回 rejected；日期或模板冲突返回 conflict"
    evidence_status: client_server_implemented_unit_verified_http_pending
    trigger: "2026-09-09 已完成幂等结果表、当前用户隔离、冲突策略、本地结果回写与负向单测；真实 HTTP 重放/断线续传待补"
  - id: U16
    method: GET
    path: "/api/app/v1/plans/day-templates"
    source_behavior: "读取可复用的任务存档；月历直接展示存档架，旧 weekly template 名称仅供兼容"
    evidence_status: client_server_implemented_unit_verified
    trigger: "新日模板路由已实现；旧 /weekly-templates 继续作为兼容接口"
  - id: U17
    method: POST
    path: "/api/app/v1/plans/day-templates"
    source_behavior: "把短计划当前安排存为任务存档，或从长计划月历新建空白存档；同名保存更新内容"
    evidence_status: client_server_implemented_unit_verified
    trigger: "短计划保存后继续编辑与另存日模板已实现；字段缺失/重名真实 HTTP 回放待补"
  - id: U18
    method: POST
    path: "/api/app/v1/plans/day-templates/{templateId}/apply-batch"
    source_behavior: "从月历可见存档架直接选择一个或多个日期套用任务存档，并显式处理覆盖/跳过/取消"
    evidence_status: client_server_implemented_unit_verified
    trigger: "覆盖/跳过显式策略、重复日期去重和跨租户模板拒绝已实现并有服务单测"
  - id: U19
    method: GET
    path: "/api/app/v1/plans/month?month=YYYY-MM"
    source_behavior: "返回完整月份的日期摘要，支撑长计划月历和前后月滑动"
    evidence_status: client_server_implemented_unit_verified
    trigger: "完整月历与横向前后月已实现；闰年 2 月 29 天服务/模型测试通过"
  - id: U20
    method: GET
    path: "/api/app/v1/plans/year?year=YYYY"
    source_behavior: "返回独立年度任务及其子任务，以及每项任务持久化的 progressPercent（0..100，100 表示任务完成）；月份跨度决定充能框边界、progressPercent 决定框内填充，两者均由同一年度任务数据驱动；兼容保留 12 个月摘要，今日页本月分页和年度主视图读取同一份年度任务"
    evidence_status: client_server_implemented_unit_verified
    trigger: "12 月摘要、年度区间和重叠展示已实现；空年份 12 月结构测试通过"
  - id: U21
    method: POST
    path: "/api/app/v1/plans/annual-segments"
    source_behavior: "按月为最小单位创建独立年度任务，附带多条子任务与完成状态；progressPercent 可省略且默认为 0，必须在 0..100；colorKey 接受兼容旧键 accent/warm/cool/neutral 与新增 coral/gold/cyan，未知值拒绝"
    evidence_status: client_server_implemented_unit_verified
    trigger: "年度任务编辑器支持起止月份、颜色和子任务；服务端 1..12 边界与子任务有效性校验、租户限定读写已通过单测"
  - id: U22
    method: PUT
    path: "/api/app/v1/plans/annual-segments/{segmentId}"
    source_behavior: "原子替换年度任务的起止月份、标题、七选一 colorKey、说明、progressPercent 和子任务列表；+10/−10、+5/−5、+1/−1 与直接完成复用此接口并将进度钳制在 0..100，100 后可减量回退；旧客户端省略 progressPercent 时保留既有值；完成确认、编辑、删除子任务均经此接口保存"
    evidence_status: client_server_implemented_unit_verified
    trigger: "编辑与 revision 冲突拒绝已实现并通过单测；真实 HTTP 回放待补"
  - id: U23
    method: DELETE
    path: "/api/app/v1/plans/annual-segments/{segmentId}"
    source_behavior: "删除当前用户的年度任务及子任务；离线端在 outbox 中保留删除操作作为补传墓碑"
    evidence_status: client_server_implemented_unit_verified
    trigger: "客户端删除墓碑、服务端当前用户限定删除与同步绑定解析已实现；重复删除真实 HTTP 回放待补"
  - id: U24
    method: DELETE
    path: "/api/app/v1/plans/day-templates/{templateId}"
    source_behavior: "删除当前用户的任务存档；离线删除进入 outbox"
    evidence_status: client_server_implemented_unit_verified
    trigger: "任务存档架的删除入口连接到在线和离线删除；离线存档更新/删除测试与 Spring 全套测试通过，同步按本地绑定解析服务端 id；真实 HTTP 回放待补"
preview_queue:
  - priority: P1
    sample: "待收样本：认证/学习/签到/统计/首页聚合 5 组正常+空+边界请求"
    requirements:
      - preserve_field_structure
      - replace_sensitive_values
compatibility_decisions:
  - id: DEC-001
    difference: "UI 全面推翻重建不影响接口契约；页面重写不改变接口边界"
    decision: "接口清单草案继续作为契约源，UI 重建期间不回改接口"
    checkpoint: "DEC-0004（RESUME 用户决策）"
  - id: DEC-002
    difference: "旧实现把长计划定义为周概览、把日模板命名为 weekly template，并让超长计划复用逐周日计划"
    decision: "自 2026-09-08 起权威语义改为短=日、长=月、超长=年；旧 /week 与 /weekly-templates 仅作迁移兼容，不再指导新 UI 或新数据模型"
    checkpoint: "DEC-0027 / progress 0040"
  - id: DEC-004
    difference: "旧年度页的季节月卡可进入长计划，且缺少子任务、完成确认和动态跨度显示"
    decision: "自 2026-09-23 起年度任务独立于月历；12 月按钮只筛选，年度任务保存用户编辑的月份跨度及多子任务；任务存档在长计划月历显式可见"
    contract_test_required: true
  - id: DEC-003
    difference: "旧同步默认已登录且全局最后修改覆盖"
    decision: "增加未登录 local profile 和登录后导入确认；按实体类型执行冲突规则，服务端身份始终从 token 解析"
    checkpoint: "DEC-0027 / progress 0040"
undocumented_route_families:
  - family: "/api/admin/v1/**"
    evidence_status: source_and_unit_verified_http_pending
    trigger: "独立管理员网站已对接现有举报、用户、团队、公告接口；真实管理员 HTTP 回放和服务器部署待验收"
admin_web_contract:
  account_controls: "0135：docs/development/后台注册控制与用户删除.md；GET/PUT /settings/registration，GET /users/{id}/deletion-preview，DELETE /users/{id}；管理员专用、持久化注册策略、删除确认/保护管理员/清理关联/事务审计"
  updated_at: "2026-09-26"
  base_url: "同域 /api；本地 Vite 转发到 http://127.0.0.1:8080"
  envelope: "HTTP 2xx 且 code=0 为成功；非 0 使用 message，401 清理网页会话"
  auth: "POST /api/admin/v1/auth/login，body=email/password/deviceId；服务端先校验密码及管理员白名单，再创建 admin_web 会话；返回 accessToken/tokenType/deviceType/deviceSlot/deviceId/userInfo"
  headers: "后续请求 Authorization: Bearer {accessToken}、X-Device-Type: admin_web、X-Device-Id；X-User-Id 不作为身份输入"
  routes:
    - "GET /auth/me；POST /auth/logout；GET /dashboard/overview"
    - "GET /reports?status&reportType&limit；GET /reports/{id}；POST /reports/{id}/review（decision/deleteContent/punishmentType/durationDays/reason）"
    - "GET /users/search?keyword&limit；GET /users/{id}、/users/{id}/reports、/users/{id}/punishments；POST /users/{id}/punishments/{punishmentId}/lift"
    - "GET /teams?keyword&status&limit；GET /teams/{id}；POST /teams/{id}/remove-member?memberUserId、/teams/{id}/dissolve"
    - "GET /announcements?limit；POST /announcements（title/content）；POST /announcements/{id}/delete"
  dashboard_fields: "userCount、availableUserCount（status=1）、teamCount（status=1）、pendingReportCount、todayStudyMinutes（当日结束的计时记录之 duration_seconds/60）"
  ordering_and_pagination: "当前管理列表为 limit 上限内的最近记录；前端最多请求 100 条，不能当作总数；概览计数另由聚合 SQL 返回"
  time_semantics: "管理列表延用现有 yyyy-MM-dd HH:mm 服务端显示字符串；概览当日按数据库会话时区的 current_date() 统计，部署时应与业务时区对齐"
  negative_paths: "密码错误 401、非管理员 403、过期/替换会话 401、缺字段 400、找不到资源 404、审核重复或非法参数 400；网络和 5xx 均展示错误不伪造成功"
  retry_and_storage: "只手动重试读取请求；写入请求不自动重试；token 仅存当前标签页 sessionStorage，退出时撤销服务端会话"
  evidence: "AdminAuthController、AdminDashboardController、现有四组管理 Controller、client/admin_web/src/api.ts；真实 HTTP 样本待收集"
---

## 2026-11-02 自定义专注与番茄学习入账

`focus/session/start` 新增可选 `durationMinutes:1..1440`，存在时从服务器接收时刻起算，旧 `endTime` 请求保持兼容。新增认证 `POST focus/session/pomodoro-study`，只取登录身份，按用户+设备随机计时ID/轮次/日期幂等写 finished 学习记录；`studySeconds`、`creditedSeconds` 与整轮完成数严格校验，重复/旧快照不重复累计。同步导入新增 `pomodoro_study/upsert`，仍需原目标账号预览确认。详细字段与迁移见 [计时阶段与学习入账](development/计时阶段与学习入账.md)。0148为本机构建证据；0150已备份/迁移/部署并在合成账号验证幂等入账，实际发行范围以 RESUME 为准。

## 2026-12-13 日任务单项完成状态

本机新增认证 `PUT /api/app/v1/plans/today/items/{itemId}/completion`，保留原整日接口。字段、版本、重放、错误和同步边界见 [今日任务增量勾选](development/今日任务增量勾选.md)。

## 2026-12-13 首页、专注与实时变更

同账号变更通知 `/ws/app`、暂停及继续专注的可选会话编号、整日保存的可选基础版本和本机草稿边界见 [首页缓存与跨端刷新](development/首页缓存与跨端刷新.md)。

# 契约清单说明

0149助手年度新建/编辑继续使用原 `POST /api/app/v1/plans/annual-segments` 与 `PUT /api/app/v1/plans/annual-segments/{segmentId}`，不新增年度写权限。新建在线id留空，clientEntityId按账号幂等；编辑保持进度和现有子任务。工具失败保留errorCode/message/requestId/source及可用HTTP状态，多对话集合为本机owner分区的ChatWorkspace v2，不新增聊天云接口。字段/迁移与120项后端、267项客户端等验收边界见 [助手年度任务修复与多对话](development/助手年度任务修复与多对话.md) 和 RESUME。

本文件为接口清单草案（`docs/planning/Innocence-接口清单草案.md`）的治理层索引：

- 完整接口清单（前台 14 组 + 后台 6 组 + WebSocket 事件表）以**草案文档为准**
- 本文件登记「实现后回放核对」的核验点，避免草案与代码漂移
- 数据库契约以 `docs/planning/Innocence-数据库表结构草案.md` 为准（第一批 42 表 + 第二批 13 表）

第四阶段沿用统计、团队、备忘录及计划的 REST 返回结构。日模板和年度子项按用户批量读取，统计趋势只读取曲线需要的数据。SQLite v12 的字段白名单、隔离与失效规则见 [首页缓存与跨端刷新](development/首页缓存与跨端刷新.md#第四阶段的只读预览)。

### 2026-12-14 三端总统计

沿用现有登录头、当前用户上下文、只读 GET、统一 JSON 响应和错误处理。无请求体，不接受用户编号切换归属。扩展 `/api/app/v1/stats/overview?days=0` 和 `/api/app/v1/stats/trend?rangeType=all`。省略参数仍为近 7 天，保留 7、30 和 7d、30d，其他值仍拒绝。概览返回整数 `rangeDays=0` 明确表示总统计。旧服务拒绝或错误回退范围时客户端保留上一次成功视图并提示，不以短期统计冒充总统计。部署时先更新后端。

总统计截至业务日当天，包含登录用户任意早期的已结束计时、有任务的计划、签到成功和失败记录。排除未来日期。保留原有效时间、每日分钟换算、去重及成功率口径，完成率按任务合计计算。按日期升序返回有记录的日期并使用 yyyy-MM-dd 标签，包含只有失败记录的日期。总统计日均值的分母为有记录的天数。空历史个人数值为零，趋势和失败记录为空数组。失败明细仍按时间倒序，队友栏沿用当前有效成员权限和当日语义。7 和 30 天仍补齐无记录日期。客户端分批显示明细，不改变汇总范围。三种预览分区和离线日期口径见[首页缓存与跨端刷新](development/首页缓存与跨端刷新.md)。
