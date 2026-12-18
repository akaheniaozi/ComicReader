import 'package:material_ui/material_ui.dart';

import '../core/search_characters.dart';

// UI terminology only. Do not change stored identifiers, requests or search input.
const _terms = {
  '狀態列': '状态栏',
  '導覽列': '导航栏',
  '訊息中心': '消息中心',
  '個人中心': '个人中心',
  '問題反饋': '问题反馈',
  '匯入': '导入',
  '壓縮檔': '压缩包',
  '後': '后',
  '略過': '跳过',
  '書夾': '书籍文件夹',
  '相片': '照片',
  '搜尋': '搜索',
  '介面': '界面',
  '設定': '设置',
  '預設': '默认',
  '登入': '登录',
  '登出': '退出登录',
  '帳號': '账号',
  '網站會員': '网站会员',
  '網路': '网络',
  '網頁': '网页',
  '快取': '缓存',
  '載入': '加载',
  '儲存': '保存',
  '儲存與紀錄': '存储与记录',
  '紀錄': '记录',
  '點選': '点击',
  '點擊': '点击',
  '檔案': '文件',
  '螢幕': '屏幕',
  '畫面': '画面',
  '資訊': '信息',
  '資料夾': '文件夹',
  '資料': '数据',
  '離線': '离线',
  '書籤': '书签',
  '重新整理': '刷新',
  '重新整理中': '刷新中',
  '連線': '连接',
  '連結': '链接',
  '複製': '复制',
  '批次': '批量',
  '清單': '列表',
  '啟用': '启用',
  '套用': '应用',
  '裝置': '设备',
  '目前': '当前',
  '取消選取': '取消选择',
  '選取': '选择',
  '佇列': '队列',
  '記憶體': '内存',
  '品質': '质量',
  '訊息': '消息',
  '捲動': '滚动',
  '回饋': '反馈',
  '進階': '高级',
  '支援': '支持',
  '軟體': '软件',
  '繁體中文': '繁体中文',
};
final _vocabulary = RegExp(
  (_terms.keys.toList()..sort((a, b) => b.length.compareTo(a.length)))
      .map(RegExp.escape)
      .join('|'),
);
String ui(BuildContext context, String value) {
  if (Localizations.maybeLocaleOf(context)?.scriptCode != 'Hans') return value;
  return simplifyForSearch(
    value.replaceAllMapped(_vocabulary, (m) => _terms[m[0]]!),
  );
}

class UiText extends StatelessWidget {
  const UiText(
    this.value, {
    super.key,
    this.style,
    this.maxLines,
    this.overflow,
    this.textAlign,
    this.softWrap,
  });
  final String value;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final TextAlign? textAlign;
  final bool? softWrap;
  @override
  Widget build(BuildContext context) => Text(
    ui(context, value),
    style: style,
    maxLines: maxLines,
    overflow: overflow,
    textAlign: textAlign,
    softWrap: softWrap,
  );
}
