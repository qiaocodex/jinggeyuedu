import 'dart:convert';

import 'package:http/http.dart' as http;

/// 词典与翻译服务。
///
/// - 本地词典为纯内置 Map，离线必可用（AC-18）。
/// - 在线翻译调用 MyMemory 公共端点（无需 API Key），失败 / 超时返回 null 降级。
class DictionaryService {
  DictionaryService({http.Client? client})
      : _client = client ?? http.Client();

  final http.Client _client;

  static const Duration _translateTimeout = Duration(seconds: 5);

  /// 内置本地小词典：词 → 释义。覆盖常见中英文词、样章高频词与测试词。
  static const Map<String, String> _localDict = <String, String>{
    // —— 常见中文词 ——
    '时间': '物质运动的持续性和顺序性的度量；也指某个时刻或一段时期。',
    '宇宙': '包括一切天体的无限空间与其中所有物质的总体。',
    '地球': '太阳系八大行星之一，人类居住的星球。',
    '太阳': '太阳系的中心天体，是一颗恒星，为地球提供光和热。',
    '生命': '生物体所表现出的生长、发育、繁殖等现象；也指事物借以生存的根本条件。',
    '人类': '人的总称，能制造并使用工具进行劳动的高等动物。',
    '历史': '对过去事件的记载与研究；也指过去事实的本身。',
    '文化': '人类在社会历史实践中所创造的物质财富和精神财富的总和。',
    '科学': '反映自然、社会、思维等客观规律的分科的知识体系。',
    '技术': '人类在生产劳动中积累的经验知识，以及体现这些经验的操作方法与技能。',
    '社会': '人们以共同的物质生产活动为基础而相互联系的总体。',
    '国家': '阶级统治的工具，由军队、警察、法庭等组成；也指一个地理区域。',
    '战争': '民族、国家、阶级或政治集团之间为达到一定目的而进行的武装斗争。',
    '和平': '没有战争或敌对行为的状态；温和、和睦。',
    '自然': '自然界；不勉强、不局促；自由发展。',
    '世界': '地球上所有地方；自然界和人类社会一切事物的总和。',
    '天空': '地面以上的高空。',
    '海洋': '地球表面连成一体的海和洋的统称。',
    '河流': '陆地表面经常性或周期性流动的水流。',
    '城市': '人口集中、工商业发达、居民以非农业人口为主的地区。',
    '乡村': '主要从事农业生产、人口分布较分散的地方。',
    '父亲': '有子女的男性；对男性长辈的称呼。',
    '母亲': '有子女的女性；对女性长辈的称呼。',
    '孩子': '儿童；子女。',
    '朋友': '彼此有交情的人。',
    '爱情': '男女之间相互爱慕的感情。',
    '理想': '对未来事物的合理设想或希望；符合希望的、使人满意的。',
    '现实': '客观存在的事物；合于客观情况的。',
    '希望': '心里想着达到某种目的或出现某种情况；愿望。',
    '绝望': '希望断绝；毫无希望。',
    '勇气': '敢做敢为、毫不畏惧的气魄。',
    '恐惧': '惊慌害怕。',
    '智慧': '辨析判断、发明创造的能力。',
    '知识': '人们在改造世界的实践中所获得的认识和经验的总和。',
    '教育': '培养人的工作；教导启发。',
    '艺术': '用形象来反映现实但比现实更具典型性的社会意识形态。',
    '文学': '以语言文字为工具形象地反映社会生活的艺术。',
    '哲学': '关于世界观、价值观、方法论的学说。',
    '思考': '进行比较深刻、周到的思维活动。',
    '记忆': '保持在脑子里的过去事物的印象；记住或想起。',
    '梦想': '对未来的美好想象；渴望。',
    '努力': '把力量尽量使出来。',
    '成功': '获得预期的结果；事情的结果令人满意。',
    '失败': '在斗争或竞赛中被对方打败；没有达到预期目的。',
    '光明': '亮光；明亮的；正义的或有希望的。',
    '黑暗': '没有光；比喻社会腐败、落后。',
    // —— 样章（三体 / 活着 / 人类简史）高频词 ——
    '三体': '示例书《三体》中的名词：由三个恒星及其行星构成的天体系统。',
    '红岸': '示例书《三体》中的名词：红岸基地，搜寻外星文明的秘密工程。',
    '智子': '示例书《三体》中的名词：由质子展开加工而成的智能粒子。',
    '恒星': '由炽热气体组成、能自身发光发热的天体。',
    '行星': '围绕恒星运行、自身不发光的天体。',
    '文明': '人类社会发展到较高阶段的状态；文化。',
    '苦难': '痛苦和灾难。',
    '生存': '保存生命；活下去。',
    '进化': '事物由简单到复杂、由低级到高级逐渐发展变化。',
    '祖先': '一个民族或家族的上代，特指年代比较久远的。',
    // —— 常见英文词 ——
    'hello': '你好',
    'world': '世界',
    'book': '书；书本',
    'read': '读；阅读',
    'time': '时间',
    'love': '爱；爱情',
    'life': '生命；生活',
    'friend': '朋友',
    'peace': '和平',
    'war': '战争',
    // —— 测试词 ——
    '静阁': '示例词：静阁，意指安静的楼阁；本应用名。',
    'apple': '苹果',
  };

  /// 本地查词（同步、纯函数）。未命中或入参为空返回 null。
  String? lookup(String word) {
    final key = word.trim();
    if (key.isEmpty) return null;
    return _localDict[key];
  }

  /// 是否为本地词典收录词。
  bool has(String word) => lookup(word) != null;

  /// 在线翻译：含中文则中→英，否则英→中。
  /// 网络异常 / 超时 / 非 200 / 解析失败均返回 null 以降级（AC-18）。
  Future<String?> translate(String text) async {
    final query = text.trim();
    if (query.isEmpty) return null;
    final containsCjk = RegExp(r'[\u4e00-\u9fff]').hasMatch(query);
    final langpair = containsCjk ? 'zh-CN|en-US' : 'en|zh-CN';
    final uri = Uri.parse(
      'https://api.mymemory.translated.net/get'
      '?q=${Uri.encodeQueryComponent(query)}'
      '&langpair=$langpair',
    );
    try {
      final response = await _client.get(uri).timeout(_translateTimeout);
      if (response.statusCode != 200) return null;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) return null;
      final responseData = decoded['responseData'];
      if (responseData is Map<String, dynamic>) {
        final translated = responseData['translatedText'];
        if (translated is String && translated.trim().isNotEmpty) {
          return translated;
        }
      }
      return null;
    } catch (_) {
      // 网络异常 / 超时 / 解析失败：降级返回 null，不向上抛出。
      return null;
    }
  }

  void dispose() {
    _client.close();
  }
}
