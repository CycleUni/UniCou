import { t, type Msg } from './i18n';

/** Maps API `audit_events.action` codes to human-readable labels; unknown codes fall back to the raw string. */
export const AUDIT_ACTIONS: Record<string, Msg> = {
  'admin.user_list': '查看使用者清單',
  'admin.user_update': '更新使用者權限或狀態',
  'admin.trust_pack_download': '下載資料審查包',
  'admin.report_view': '查看檢舉內容',
  'admin.question_set_unshare': '停止分享題目集',
  'admin.course_teacher_assign': '指派課程教師',

  'auth.login': '登入',
  'auth.register_google': '透過 Google 註冊',
  'auth.register_apple': '透過 Apple 註冊',
  'auth.register_school': '透過學校帳號註冊',
  'auth.register_password': '以密碼註冊',
  'auth.register_uniauth': '透過 CycleUni 帳號註冊',
  'auth.rebind_identity': '重新綁定登入身分',
  'auth.reauth': '重新驗證身分',
  'auth.logout_all': '登出所有裝置',
  'auth.refresh_channel_mismatch': '權杖更新通道不符',
  'auth.refresh_replay': '偵測到權杖重複使用',
  'auth.refresh_uniauth_revoked': 'CycleUni 帳號授權已撤銷',
  'auth.passkey_add': '新增通行密鑰',
  'auth.second_factor': '設定雙重驗證',
  'auth.passkey_rename': '重新命名通行密鑰',
  'auth.passkey_remove': '移除通行密鑰',

  'account.delete': '刪除帳號',
  'account.invite_expired': '邀請帳號已過期',
  'account.data_export': '匯出個人資料',
  'account.merge': '合併帳號',
  'account.terms_accept': '同意服務條款',

  'teacher_application.submit': '提出教師資格申請',
  'teacher_application.withdraw': '撤回教師資格申請',
  'teacher_application.approve': '核准教師資格申請',
  'teacher_application.reject': '退回教師資格申請',
  'teacher_application.close': '關閉教師資格申請',
  'teacher.self_service': '自動啟用教師身分',
  'teacher.self_expired': '未開課，教師身分改回學生',
  'teacher.auto_approve': '自動核准教師資格',

  'site_notice.publish': '發布全站公告',
  'site_notice.withdraw': '撤下全站公告',

  'school.create': '建立學校',
  'school.update': '更新學校資料',
  'school.delete': '刪除學校',
  'school.sso_update': '更新校務帳號登入設定',
  'school.sso_delete': '移除校務帳號登入設定',
  'school.teacher_rules': '更新教師自動核准規則',
  'school.link': '關聯學校',
  'school.roster_source_update': '更新校務名單來源設定',
  'school.roster_sync': '執行校務名單同步',
  'school.periods': '更新學校節次表',

  'settings.periods': '更新預設節次表',
  'report.resolve': '處理檢舉案件',

  'course.create': '建立課程',
  'course.settings': '更新課程設定',
  'course.meetings': '更新上課時間',
  'course.periods': '更新課程節次表',
  'course.join_code_reset': '重設加課碼',
  'course.join_code_disable': '停用加課碼',
  'course.delete': '刪除課程',
  'course.archive': '封存課程',
  'course.unarchive': '取消封存課程',
  'course.copy': '複製課程',
  'course.ta_add': '新增課程助教',
  'course.ta_remove': '移除課程助教',
  'course.teacher_add': '新增協同教師',
  'course.teacher_remove': '移除協同教師',

  'roster.add': '新增修課成員',
  'roster.remove': '移除修課成員',
  'roster.leave': '退出課程',
  'roster.student_no': '更新學號',
  'roster.import': '匯入修課名單',
  'roster.reorder': '調整座號順序',
  'roster.sync_remove': '同步移除修課成員',
  'roster.freeze': '凍結正式名單',
  'roster.unfreeze': '解除凍結正式名單',
  'roster.auditing': '變更試聽生狀態',
  'roster.invite_renew': '重新發送課程邀請',
  'roster.student_no_match': '依學號配對匯入成員',
  'roster.restore': '復原課程成員',
  'roster.list_save': '儲存常用名單',
  'roster.list_delete': '刪除常用名單',

  'group.create': '建立分組',
  'group.update': '更新分組',
  'group.members': '調整分組成員',
  'group.delete': '刪除分組',
  'group.disband_all': '解散全部分組',
  'group.layout': '調整分組座位配置',
  'group.auto': '自動分組',

  'activity.create': '建立課堂活動',
  'activity.copy': '複製課堂活動',
  'activity.import': '匯入題目',
  'activity.reset': '重置活動作答紀錄',
  'activity.keep_images': '延長作答圖片保留期間',
  'activity.export_qti': '匯出 QTI 題庫',
  'activity.delete': '刪除課堂活動',
  'activity.restore': '復原課堂活動',

  'attendance.create': '建立點名',
  'attendance.delete': '刪除點名',
  'attendance.restore': '復原點名',
  'attendance.override': '手動調整點名狀態',
  'attendance.export': '匯出點名紀錄',
  'attendance.schedule.create': '建立定期點名排程',
  'attendance.schedule.update': '更新定期點名排程',
  'attendance.schedule.restore': '復原定期點名排程',
  'attendance.schedule.delete': '刪除定期點名排程',

  'assignment.create': '建立作業',
  'assignment.delete': '刪除作業',
  'assignment.restore': '復原作業',
  'assignment.submit': '繳交作業',
  'assignment.grade': '批改作業',
  'assignment.keep_files': '延長作業檔案保留期間',

  'announcement.create': '發布課程公告',
  'announcement.update': '更新課程公告',
  'announcement.delete': '刪除課程公告',
  'announcement.restore': '復原課程公告',

  'discussion.create': '建立討論主題',
  'discussion.update': '更新討論主題',
  'discussion.delete': '刪除討論主題',
  'discussion.restore': '復原討論主題',
  'discussion.reply_delete': '刪除討論留言',
  'discussion.reply_restore': '復原討論留言',

  'messages.open': '開啟課程訊息',
  'messages.close': '關閉課程訊息',

  'export.request': '申請匯出課程資料',
  'export.download': '下載課程資料匯出檔',

  'grade.scheme': '更新成績計算設定',
  'gradebook.fill': '批次填入成績',

  'alert.settings': '更新學習預警設定',
  'alert.update': '更新學習預警狀態',
  'alert.care': '記錄學習關懷',

  'exam.questions_pick': '設定隨機抽題',
  'exam.window': '調整考試作答時段',
  'exam.grade': '手動批改試題',
  'exam.grade_bulk': '批次批改試題',
  'exam.key_update': '更新試題參考答案',
  'exam.score_correction': '執行試題給分更正',
};

/** Maps API `audit_events.target_type` codes to human-readable labels; unknown codes fall back to the raw string. */
export const AUDIT_TARGET_TYPES: Record<string, Msg> = {
  school: '學校#audit-target',
  user: '使用者#audit-target',
  report: '檢舉#audit-target',
  question_set: '題目集#audit-target',
  site_notice: '全站公告',
  teacher_application: '教師申請#audit-target',
  setting: '系統設定#audit-target',
  refresh_family: '登入工作階段#audit-target',
  passkey: '通行密鑰#audit-target',
  course: '課程#audit-target',
  roster_import: '名單匯入#audit-target',
  group: '分組#audit-target',
  activity: '課堂活動#audit-target',
  attendance: '點名#audit-target',
  attendance_schedule: '點名排程#audit-target',
  assignment: '作業#audit-target',
  discussion: '討論主題#audit-target',
  discussion_reply: '討論留言#audit-target',
  announcement: '課程公告#audit-target',
  export: '匯出檔#audit-target',
  learning_alert: '學習預警#audit-target',
  response: '作答紀錄#audit-target',
};

export function actionLabel(action: string): string {
  const key = AUDIT_ACTIONS[action];
  return key ? t(key) : action;
}

export function targetTypeLabel(targetType: string): string {
  const key = AUDIT_TARGET_TYPES[targetType];
  return key ? t(key) : targetType;
}
