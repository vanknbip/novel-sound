/// Bảng thuật ngữ Trung → Việt cho các nhãn do server/plugin trả về
/// (thể loại/tag, trạng thái truyện, tên nguồn/kênh, số lượng dạng
/// "10.8万人在读"...).
///
/// CHỈ dùng khi hiển thị lên giao diện. Không dùng giá trị đã dịch để
/// so khớp, lọc, lưu trữ hay gửi lại cho API — những chỗ đó phải giữ
/// nguyên giá trị gốc tiếng Trung mà server/plugin cung cấp, vì đó là
/// khóa định danh phía server. Nhãn nào không có trong bảng sẽ được
/// giữ nguyên như cũ để không làm mất thông tin.
library;

/// Bảng tra nhãn: khóa là nhãn gốc tiếng Trung (đã trim), giá trị là
/// bản dịch tiếng Việt dùng để hiển thị.
const Map<String, String> _zhViLabels = <String, String>{
  // ---- Thể loại / tag ----
  '玄幻': 'Huyền huyễn',
  '都市': 'Đô thị',
  '重生': 'Trọng sinh',
  '穿越': 'Xuyên không',
  '学霸': 'Học bá',
  '神豪': 'Thần hào',
  '种田': 'Điền văn',
  '群像': 'Quần tượng',
  '谋战': 'Mưu chiến',
  '天才': 'Thiên tài',
  '武将': 'Võ tướng',
  '特种兵': 'Đặc chủng binh',
  '山海经': 'Sơn Hải Kinh',
  '破案': 'Phá án',
  '剑道': 'Kiếm đạo',
  '大唐': 'Đại Đường',
  '卡牌': 'Thẻ bài',
  '漫威': 'Marvel',
  '红楼衍生': 'Phái sinh Hồng Lâu',
  '轻小说': 'Light novel',
  '惊悚游戏': 'Trò chơi kinh dị',
  '公版衍生': 'Phái sinh công bản',
  '双向救赎': 'Cứu rỗi hai chiều',
  '宋朝': 'Tống triều',
  '科技': 'Khoa học',
  '女帝': 'Nữ đế',
  '如懿衍生': 'Phái sinh Như Ý',
  '海岛': 'Hải đảo',
  '明朝': 'Minh triều',
  '穿书': 'Xuyên thư',
  '综漫': 'Tổng mạn',
  '风水秘术': 'Bí thuật phong thủy',
  '萌宠': 'Thú cưng',
  '灵魂互换': 'Hoán đổi linh hồn',
  '争霸': 'Tranh bá',
  '系统': 'Hệ thống',
  '大小姐': 'Đại tiểu thư',
  '多女主': 'Nhiều nữ chính',
  '奥特同人': 'Đồng nhân Ultraman',
  '捉鬼': 'Bắt quỷ',
  '西游衍生': 'Phái sinh Tây Du',
  '都市种田': 'Đô thị điền văn',
  '仙侠': 'Tiên hiệp',
  '武侠': 'Võ hiệp',
  '悬疑': 'Huyền nghi',
  '灵异': 'Linh dị',
  '历史': 'Lịch sử',
  '军事': 'Quân sự',
  '游戏': 'Trò chơi',
  '体育': 'Thể thao',
  '科幻': 'Khoa học viễn tưởng',
  '奇幻': 'Kỳ ảo',
  '言情': 'Ngôn tình',
  '耽美': 'Đam mỹ',
  '百合': 'Bách hợp',
  '校园': 'Thanh xuân vườn trường',
  '职场': 'Nơi làm việc',
  '豪门': 'Hào môn',
  '总裁': 'Tổng tài',
  '宫斗': 'Cung đấu',
  '宅斗': 'Trạch đấu',
  '末世': 'Mạt thế',
  '无限流': 'Vô hạn lưu',
  '快穿': 'Xuyên nhanh',
  '甜宠': 'Sủng ngọt',
  '虐恋': 'Ngược luyến',
  '复仇': 'Báo thù',
  '逆袭': 'Nghịch tập',
  '打脸': 'Vả mặt',
  '爽文': 'Sảng văn',
  '赘婿': 'Ở rể',
  '神医': 'Thần y',
  '兵王': 'Binh vương',
  '战神': 'Chiến thần',
  '龙王': 'Long vương',
  '修仙': 'Tu tiên',
  '修真': 'Tu chân',
  '洪荒': 'Hồng hoang',
  '封神': 'Phong thần',
  '三国': 'Tam quốc',
  '秦汉': 'Tần Hán',
  '唐朝': 'Đường triều',
  '清朝': 'Thanh triều',
  '民国': 'Dân quốc',
  '抗战': 'Kháng chiến',
  '谍战': 'Điệp chiến',
  '刑侦': 'Hình trinh',
  '盗墓': 'Đạo mộ',
  '探险': 'Thám hiểm',
  '美食': 'Ẩm thực',
  '直播': 'Livestream',
  '电竞': 'Esports',
  '赛车': 'Đua xe',
  '钓鱼': 'Câu cá',
  '种田文': 'Điền văn',
  '年代文': 'Văn niên đại',
  '空间': 'Không gian',
  '异能': 'Dị năng',
  '超能力': 'Siêu năng lực',
  '丧尸': 'Tang thi',
  '机甲': 'Cơ giáp',
  '星际': 'Tinh tế',
  '兽世': 'Thú thế',
  '原始': 'Nguyên thủy',
  '远古': 'Viễn cổ',
  '巫师': 'Vu sư',
  '魔法': 'Ma pháp',
  '斗气': 'Đấu khí',
  '斗罗': 'Đấu La',
  '火影': 'Naruto',
  '海贼': 'One Piece',
  '龙珠': 'Dragon Ball',
  '柯南': 'Conan',
  '哈利波特': 'Harry Potter',
  '漫威同人': 'Đồng nhân Marvel',
  'DC同人': 'Đồng nhân DC',
  '诸天': 'Chư thiên',
  '万界': 'Vạn giới',
  '模拟': 'Mô phỏng',
  '签到': 'Điểm danh',
  '抽奖': 'Quay thưởng',
  '钓鱼佬': 'Dân câu',
  '赶海': 'Đuổi biển',
  '乡村': 'Nông thôn',
  '山村': 'Sơn thôn',
  '渔村': 'Ngư thôn',
  '致富': 'Làm giàu',
  '赚钱': 'Kiếm tiền',
  '养娃': 'Nuôi con',
  '带娃': 'Mang theo con',
  '团宠': 'Đoàn sủng',
  '萌宝': 'Manh bảo',
  '奶爸': 'Bố bỉm',
  '宝妈': 'Mẹ bỉm',
  '闪婚': 'Cưới chớp nhoáng',
  '先婚后爱': 'Cưới trước yêu sau',
  '破镜重圆': 'Gương vỡ lại lành',
  '追妻火葬场': 'Truy thê hỏa táng tràng',
  '白月光': 'Bạch nguyệt quang',
  '朱砂痣': 'Chu sa chí',
  '替身': 'Thế thân',
  '马甲': 'Thân phận ẩn',
  '读心术': 'Độc tâm thuật',
  '心声': 'Tiếng lòng',
  '弹幕': 'Đạn mạc',
  '综艺': 'Tống nghệ',
  '娱乐圈': 'Giới giải trí',
  '影帝': 'Ảnh đế',
  '影后': 'Ảnh hậu',
  '顶流': 'Đỉnh lưu',
  '选秀': 'Tuyển tú',
  '造星': 'Tạo sao',
  '导演': 'Đạo diễn',
  '编剧': 'Biên kịch',
  '演员': 'Diễn viên',
  '歌手': 'Ca sĩ',
  '作家': 'Tác giả',
  '画家': 'Họa sĩ',
  '设计师': 'Nhà thiết kế',
  '律师': 'Luật sư',
  '医生': 'Bác sĩ',
  '教师': 'Giáo viên',
  '教授': 'Giáo sư',
  '科学家': 'Nhà khoa học',
  '工程师': 'Kỹ sư',
  '程序员': 'Lập trình viên',
  '黑客': 'Hacker',
  '特工': 'Đặc công',
  '杀手': 'Sát thủ',
  '佣兵': 'Lính đánh thuê',
  '保镖': 'Vệ sĩ',
  '司机': 'Tài xế',
  '厨师': 'Đầu bếp',
  '农民': 'Nông dân',
  '商人': 'Thương nhân',
  '企业家': 'Doanh nhân',
  '官员': 'Quan viên',
  '皇帝': 'Hoàng đế',
  '王爷': 'Vương gia',
  '太子': 'Thái tử',
  '公主': 'Công chúa',
  '皇后': 'Hoàng hậu',
  '妃子': 'Phi tử',
  '宫女': 'Cung nữ',
  '太监': 'Thái giám',
  '将军': 'Tướng quân',
  '元帅': 'Nguyên soái',
  '士兵': 'Binh sĩ',
  '警察': 'Cảnh sát',
  '消防员': 'Lính cứu hỏa',
  '护士': 'Y tá',
  '空姐': 'Tiếp viên hàng không',
  '模特': 'Người mẫu',
  '网红': 'Hot mạng',
  '主播': 'Streamer',
  'UP主': 'UP chủ',

  // ---- Thể loại phổ biến bổ sung ----
  '都市脑洞': 'Đô thị não động',
  '玄幻脑洞': 'Huyền huyễn não động',
  '男频': 'Nam tần',
  '女频': 'Nữ tần',
  '古代言情': 'Ngôn tình cổ đại',
  '现代言情': 'Ngôn tình hiện đại',
  '幻想言情': 'Ngôn tình huyền ảo',
  '青春': 'Thanh xuân',
  '治愈': 'Chữa lành',
  '搞笑': 'Hài hước',
  '冒险': 'Mạo hiểm',
  '恐怖': 'Kinh dị',
  '推理': 'Suy luận',
  '犯罪': 'Tội phạm',
  '战争': 'Chiến tranh',
  '谍战剧': 'Phim điệp chiến',
  '都市日常': 'Đô thị đời thường',
  '都市高武': 'Đô thị cao võ',
  '悬疑脑洞': 'Huyền nghi não động',
  '历史脑洞': 'Lịch sử não động',
  '历史古代': 'Lịch sử cổ đại',
  '抗战谍战': 'Kháng chiến điệp chiến',
  '游戏体育': 'Trò chơi thể thao',
  '科幻末世': 'Khoa học viễn tưởng mạt thế',
  '悬疑灵异': 'Huyền nghi linh dị',
  '古言': 'Cổ ngôn',
  '现言': 'Hiện ngôn',
  '玄幻言情': 'Ngôn tình huyền huyễn',
  '仙侠奇缘': 'Tiên hiệp kỳ duyên',
  '青春甜宠': 'Thanh xuân sủng ngọt',
  '宫斗宅斗': 'Cung đấu trạch đấu',
  '豪门总裁': 'Hào môn tổng tài',
  '民国言情': 'Ngôn tình dân quốc',
  '古言脑洞': 'Cổ ngôn não động',
  '现言脑洞': 'Hiện ngôn não động',
  '女频悬疑': 'Nữ tần huyền nghi',
  '日常': 'Đời thường',
  '高武': 'Cao võ',
  '低武': 'Thấp võ',
  '国术': 'Quốc thuật',
  '古武': 'Cổ võ',
  '诡异': 'Quỷ dị',
  '规则怪谈': 'Quy tắc quái đàm',
  '克苏鲁': 'Cthulhu',
  '领主': 'Lãnh chúa',
  '骑士': 'Kỵ sĩ',
  '婚恋': 'Hôn nhân tình yêu',

  // ---- Trạng thái ----
  '连载中': 'Đang ra',
  '已完结': 'Đã hoàn thành',
  '完结': 'Hoàn thành',
  '连载': 'Đang ra',
  '断更': 'Ngừng cập nhật',
  '停更': 'Tạm ngừng',
  '更新中': 'Đang cập nhật',
  '完本': 'Trọn bộ',

  // ---- Tên nguồn / kênh ----
  '官方全媒体书源': 'Nguồn chính thức đa phương tiện',
  '小说': 'Truyện',
  '听书': 'Nghe sách',
  '短剧': 'Phim ngắn',
  '漫剧': 'Truyện tranh động',
  '漫画': 'Truyện tranh',
  '书籍': 'Sách',
  '推荐': 'Đề xuất',
  '看剧': 'Xem phim',
  '视频': 'Video',
  '全部': 'Tất cả',
  '首页': 'Trang chủ',
  '搜索': 'Tìm kiếm',
  '分类': 'Thể loại',
  '榜单': 'Bảng xếp hạng',
  '评论': 'Bình luận',
  '未知作者': 'Tác giả không rõ',
  '本地书籍': 'Sách local',
  '书源': 'Nguồn sách',
  '书架': 'Kệ sách',
  '发现': 'Khám phá',
  '新书': 'Sách mới',
  '热门': 'Phổ biến',
  '精品': 'Tinh phẩm',
  '免费': 'Miễn phí',
};

/// Tra một nhãn đơn (đã trim) trong bảng; trả về null nếu không có.
String? _lookupLabel(String trimmed) => _zhViLabels[trimmed];

/// Dịch một nhãn đã trim, gồm cả dạng ghép bằng '·' hoặc '/'.
/// Dạng ghép chỉ dịch khi MỌI phần đều tra được trong bảng; chỉ cần
/// một phần không tra được thì trả về null để nơi gọi giữ nguyên gốc
/// (tránh hiển thị nửa Trung nửa Việt).
String? _translateTrimmed(String trimmed) {
  final single = _lookupLabel(trimmed);
  if (single != null) {
    return single;
  }
  if (!trimmed.contains('·') && !trimmed.contains('/')) {
    return null;
  }
  // Tách theo '·' hoặc '/', giữ lại dấu phân cách gốc để ghép lại.
  final parts = trimmed.split(RegExp(r'[·/]'));
  final separators = RegExp(
    r'[·/]',
  ).allMatches(trimmed).map((match) => match.group(0)!).toList();
  if (parts.length < 2 || separators.length != parts.length - 1) {
    return null;
  }
  final translatedParts = <String>[];
  for (final part in parts) {
    final translated = _lookupLabel(part.trim());
    if (translated == null) {
      return null;
    }
    translatedParts.add(translated);
  }
  final buffer = StringBuffer(translatedParts.first);
  for (var i = 0; i < separators.length; i++) {
    buffer
      ..write(separators[i])
      ..write(translatedParts[i + 1]);
  }
  return buffer.toString();
}

/// Dịch nhãn server/plugin từ tiếng Trung sang tiếng Việt để hiển thị.
///
/// - Tra bảng theo chuỗi đã trim khoảng trắng; không có trong bảng thì
///   trả nguyên [input] (kể cả khoảng trắng gốc).
/// - Hashtag dạng '#都市种田' được dịch thành '#Đô thị điền văn'
///   (bỏ '#' tra rồi ghép lại).
/// - Chuỗi ghép bằng '·' hoặc '/' chỉ dịch khi mọi phần đều tra được,
///   ngược lại giữ nguyên.
///
/// Chỉ dùng cho hiển thị; không dùng kết quả để so khớp/gửi API.
String zhViLabel(String input) {
  final trimmed = input.trim();
  if (trimmed.isEmpty) {
    return input;
  }
  if (trimmed.startsWith('#') && trimmed.length > 1) {
    final inner = trimmed.substring(1).trim();
    final translated = _translateTrimmed(inner);
    if (translated != null) {
      return '#$translated';
    }
    return input;
  }
  return _translateTrimmed(trimmed) ?? input;
}

/// Hậu tố số lượng phía sau đơn vị 万/亿 và bản dịch hiển thị của chúng.
const Map<String, String> _countSuffixes = <String, String>{
  '人在读': 'người đang đọc',
  '人': 'người',
  '热度': 'độ hot',
  '字': 'chữ',
};

/// Mẫu số lượng của server: số (có thể thập phân) + đơn vị 万/亿 +
/// hậu tố 人在读/人/热度/字 (hoặc rỗng).
final RegExp _countPattern = RegExp(r'^(\d+(?:\.\d+)?)(万|亿)(人在读|人|热度|字)?$');

/// Định dạng phần số theo kiểu Việt: phần nguyên từ 1000 trở lên thêm
/// dấu chấm ngăn nghìn, phần thập phân dùng dấu phẩy.
/// Ví dụ: '9320' -> '9.320', '10.8' -> '10,8', '9320.5' -> '9.320,5'.
String _formatCountNumber(String raw) {
  final dotIndex = raw.indexOf('.');
  final integerPart = dotIndex < 0 ? raw : raw.substring(0, dotIndex);
  final fractionPart = dotIndex < 0 ? null : raw.substring(dotIndex + 1);

  final buffer = StringBuffer();
  for (var i = 0; i < integerPart.length; i++) {
    if (i > 0 && (integerPart.length - i) % 3 == 0) {
      buffer.write('.');
    }
    buffer.write(integerPart[i]);
  }
  if (fractionPart != null && fractionPart.isNotEmpty) {
    buffer
      ..write(',')
      ..write(fractionPart);
  }
  return buffer.toString();
}

/// Biến đổi chuỗi số lượng của server sang dạng hiển thị tiếng Việt.
///
/// Ví dụ:
/// - '10.8万人在读' -> '10,8 vạn người đang đọc'
/// - '9320万热度' -> '9.320 vạn độ hot'
/// - '159.5万字' -> '159,5 vạn chữ'
/// - '1.2亿' -> '1,2 ức'
/// - '人在读' (không số) -> 'Người đang đọc'
/// - '热度' (đứng một mình) -> 'Độ hot'
///
/// Không khớp mẫu thì trả nguyên [input]; riêng khi [input] đúng là
/// một nhãn trong bảng [zhViLabel] thì trả bản dịch của nhãn đó.
/// Số nguyên lớn không kèm đơn vị được giữ nguyên.
///
/// Chỉ dùng cho hiển thị; không dùng kết quả để so khớp/gửi API.
String zhViCountText(String input) {
  final trimmed = input.trim();
  if (trimmed == '人在读') {
    return 'Người đang đọc';
  }
  if (trimmed == '热度') {
    return 'Độ hot';
  }
  final match = _countPattern.firstMatch(trimmed);
  if (match == null) {
    return zhViLabel(input);
  }
  final number = _formatCountNumber(match.group(1)!);
  final unit = match.group(2) == '亿' ? 'ức' : 'vạn';
  final suffix = match.group(3);
  if (suffix == null) {
    return '$number $unit';
  }
  return '$number $unit ${_countSuffixes[suffix]}';
}
