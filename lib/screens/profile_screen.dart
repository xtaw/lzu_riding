import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/token_storage.dart';
import '../services/xiaoan_api.dart';
import 'login_screen.dart';
import 'wallet_screen.dart';

class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final _api = XiaoanApi();
  final _storage = TokenStorage();

  bool _loading = true;
  bool _loggedIn = true;
  String? _error;
  bool _showPhone = false;

  Map<String, dynamic>? _person;
  Map<String, dynamic>? _account;
  String? _accountError;
  Map<String, dynamic>? _cardsData;
  String? _cardsError;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });

    final token = await _storage.getAccessToken();
    if (token == null || token.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loggedIn = false;
        _loading = false;
      });
      return;
    }

    Map<String, dynamic> person;
    try {
      person = await _api.getPersonInfo();
    } on XiaoanApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        if (_isLoggedOutError(e)) {
          _loggedIn = false;
        } else {
          _error = '获取个人信息失败：${e.message}';
        }
      });
      return;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '获取个人信息失败：$e';
      });
      return;
    }

    final pin = _str(person['pin']) ?? await _api.getStoredPin() ?? '';
    final serviceId = _str(person['serviceId']) ?? '';

    Map<String, dynamic>? account;
    String? accountError;
    Map<String, dynamic>? cards;
    String? cardsError;

    if (pin.isEmpty || serviceId.isEmpty) {
      accountError = '个人信息里缺少 pin 或服务区，无法查询';
      cardsError = accountError;
    } else {
      Future<void> loadAccount() async {
        try {
          account = await _api.getUserAccount(pin: pin, serviceId: serviceId);
        } catch (e) {
          accountError = _errText(e);
        }
      }

      Future<void> loadCards() async {
        try {
          cards = await _api.getUserRidingCards(pin: pin, serviceId: serviceId);
        } catch (e) {
          cardsError = _errText(e);
        }
      }

      await Future.wait([loadAccount(), loadCards()]);
    }

    if (!mounted) return;
    setState(() {
      _loggedIn = true;
      _person = person;
      _account = account;
      _accountError = accountError;
      _cardsData = cards;
      _cardsError = cardsError;
      _loading = false;
    });
  }

  bool _isLoggedOutError(XiaoanApiException e) =>
      const {'00005', '00006', '00013', '00015'}.contains(e.code) ||
      e.message.contains('refreshToken');

  String _errText(Object e) =>
      e is XiaoanApiException ? e.message : e.toString();

  static String? _str(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    return s.isEmpty || s == 'null' ? null : s;
  }

  static num? _num(dynamic v) {
    if (v is num) return v;
    return num.tryParse(v?.toString() ?? '');
  }

  static DateTime? _date(dynamic v) {
    final s = _str(v);
    return s == null ? null : DateTime.tryParse(s);
  }

  static String _fmtDate(DateTime d) {
    String two(int x) => x.toString().padLeft(2, '0');
    return '${d.year}-${two(d.month)}-${two(d.day)}';
  }

  static String _yuan(num cents) => (cents / 100).toStringAsFixed(2);

  static String _maskName(String name) {
    if (name.length <= 1) return name;
    return name[0] + '*' * (name.length - 1);
  }

  static String _maskPhone(String phone) {
    if (phone.length != 11) return phone;
    return '${phone.substring(0, 3)}****${phone.substring(7)}';
  }

  String? get _username => _str(_person?['username']);

  String? get _realName => _str(_person?['authName']);

  String get _displayName {
    final u = _username;
    if (u != null) return u;
    final r = _realName;
    if (r != null) return _maskName(r);
    return '未设置昵称';
  }

  String? get _phone => _str(_person?['phone'])?.replaceFirst('+86-', '');

  String? get _avatarUrl {
    final a = _str(_person?['avatar']) ?? _str(_person?['icon']);
    return a != null && a.startsWith('http') ? a : null;
  }

  Map<String, dynamic>? get _wallet {
    final w = _account?['user_wallet'];
    return w is Map ? w.cast<String, dynamic>() : null;
  }

  List<Map<String, dynamic>> _cardList(String key) {
    final list = _cardsData?[key];
    if (list is! List) return [];
    return list.whereType<Map>().map((e) => e.cast<String, dynamic>()).toList();
  }

  List<Map<String, dynamic>> get _activeCards {
    final used = _cardList('used');
    if (used.isNotEmpty) return used;
    final fallback = _account?['user_riding_card'];
    return fallback is Map ? [fallback.cast<String, dynamic>()] : const [];
  }

  List<Map<String, dynamic>> get _expiredCards {
    final list = _cardList('expired');
    list.sort((a, b) {
      final da = _date(a['card_expired_date']);
      final db = _date(b['card_expired_date']);
      if (da == null || db == null) return 0;
      return db.compareTo(da);
    });
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('个人中心'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
            tooltip: '刷新',
          ),
        ],
      ),
      body: _buildBody(context),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (!_loggedIn) {
      return _CenteredMessage(
        icon: Icons.person_off_outlined,
        text: '未登录或登录已失效',
        actionLabel: '去登录',
        onAction: () => Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (_) => false,
        ),
      );
    }
    if (_error != null) {
      return _CenteredMessage(
        icon: Icons.error_outline,
        text: _error!,
        actionLabel: '重试',
        onAction: _load,
      );
    }
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          _buildUserCard(context),
          const SizedBox(height: 12),
          _buildBalanceCard(context),
          const SizedBox(height: 12),
          _buildCardsSection(context),
        ],
      ),
    );
  }

  Widget _buildUserCard(BuildContext context) {
    final theme = Theme.of(context);
    final phone = _phone;
    final pin = _str(_person?['pin']);
    final avatar = _avatarUrl;
    final izAuth = _person?['izAuth'] == true;
    final realName = _realName;
    final createdAt = _date(_person?['createdAt']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 28,
                  backgroundColor: theme.colorScheme.primaryContainer,
                  foregroundImage: avatar != null ? NetworkImage(avatar) : null,
                  child: Icon(Icons.person,
                      size: 32, color: theme.colorScheme.onPrimaryContainer),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _displayName,
                        style: theme.textTheme.titleLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      _Tag(
                        text: izAuth ? '已实名' : '未实名',
                        color: izAuth
                            ? theme.colorScheme.primary
                            : theme.colorScheme.outline,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const Divider(height: 24),
            _InfoRow(
              label: '账号',
              value: phone == null
                  ? '未知'
                  : (_showPhone ? phone : _maskPhone(phone)),
              trailing: phone == null
                  ? null
                  : IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: Icon(_showPhone
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined),
                      tooltip: _showPhone ? '隐藏' : '显示完整号码',
                      onPressed: () => setState(() => _showPhone = !_showPhone),
                    ),
            ),
            if (_username != null && realName != null)
              _InfoRow(label: '实名', value: _maskName(realName)),
            if (pin != null)
              _InfoRow(
                label: '用户 PIN',
                value: pin,
                trailing: IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.copy, size: 18),
                  tooltip: '复制',
                  onPressed: () => _copy(pin, '已复制 PIN'),
                ),
              ),
            if (createdAt != null)
              _InfoRow(label: '注册时间', value: _fmtDate(createdAt)),
          ],
        ),
      ),
    );
  }

  Widget _buildBalanceCard(BuildContext context) {
    final theme = Theme.of(context);
    final wallet = _wallet;
    final balance = _num(wallet?['balance']);
    final recharge = _num(wallet?['recharge']);
    final present = _num(wallet?['present']);
    final inDebt = balance != null && balance < 0;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.account_balance_wallet_outlined,
                    color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Text('钱包余额', style: theme.textTheme.titleMedium),
              ],
            ),
            const SizedBox(height: 12),
            if (_accountError != null)
              Text('查询失败：$_accountError',
                  style: TextStyle(color: theme.colorScheme.error))
            else if (balance == null)
              const Text('暂无余额信息')
            else ...[
              Text(
                '¥${_yuan(balance)}',
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: inDebt ? theme.colorScheme.error : null,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (inDebt)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    '钱包有 ${_yuan(-balance)} 元欠款，可能影响用车',
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              if (recharge != null || present != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    [
                      if (recharge != null) '充值 ¥${_yuan(recharge)}',
                      if (present != null) '赠送 ¥${_yuan(present)}',
                    ].join('　'),
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildCardsSection(BuildContext context) {
    final theme = Theme.of(context);
    final active = _activeCards;
    final expired = _expiredCards;
    final costUse = _str(_cardsData?['cost_use']);
    final ruleInfo = _str(_cardsData?['rule_info']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.card_membership, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('骑行卡', style: theme.textTheme.titleMedium),
                ),
                FilledButton.tonal(
                  onPressed: _openWallet,
                  child: const Text('可购买的卡'),
                ),
              ],
            ),
            if (ruleInfo != null)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(ruleInfo,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
              ),
            const SizedBox(height: 12),
            if (_cardsError != null && active.isEmpty)
              Text('查询失败：$_cardsError',
                  style: TextStyle(color: theme.colorScheme.error))
            else if (active.isEmpty)
              const Text('暂无有效骑行卡')
            else
              ...active.map((c) => Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _RidingCardView(
                      card: c,
                      inUse: costUse != null && _str(c['id']) == costUse,
                    ),
                  )),
            if (expired.isNotEmpty)
              Theme(
                data: theme.copyWith(dividerColor: Colors.transparent),
                child: ExpansionTile(
                  tilePadding: EdgeInsets.zero,
                  childrenPadding: EdgeInsets.zero,
                  title: Text('已过期（${expired.length}）',
                      style: theme.textTheme.bodyMedium),
                  children: expired.map((c) {
                    final start = _date(c['start_time']);
                    final end = _date(c['card_expired_date']);
                    final used = _num(c['total_used_times']);
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      leading:
                          Icon(Icons.history, color: theme.colorScheme.outline),
                      title: Text(_str(c['name']) ?? '骑行卡'),
                      subtitle: Text([
                        if (start != null && end != null)
                          '${_fmtDate(start)} 至 ${_fmtDate(end)}',
                        if (used != null) '共骑行 $used 次',
                      ].join('　')),
                    );
                  }).toList(),
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _openWallet() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => WalletScreen(
          pin: _str(_person?['pin']),
          serviceId: _str(_person?['serviceId']),
        ),
      ),
    );
    if (mounted) _load();
  }

  Future<void> _copy(String text, String toast) async {
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(toast)));
  }
}

class _RidingCardView extends StatelessWidget {
  const _RidingCardView({required this.card, required this.inUse});

  final Map<String, dynamic> card;
  final bool inUse;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final s = _ProfileScreenState._str;
    final n = _ProfileScreenState._num;
    final d = _ProfileScreenState._date;
    final fmt = _ProfileScreenState._fmtDate;

    final name = s(card['name']) ?? '骑行卡';
    final tag = s(card['description_tag']);
    final start = d(card['start_time']);
    final end = d(card['card_expired_date']);
    final limited = n(card['iz_total_times']) == 1;
    final remain = n(card['remain_times']);
    final total = n(card['rece_times']);
    final usedTimes = n(card['total_used_times']);
    final freeSec = n(card['free_time_second']) ?? 0;
    final freeCent = n(card['free_money_cent']) ?? 0;
    final freeMeter = n(card['free_distance_meter']) ?? 0;
    final payCent = n(card['pay_money']);
    final areas = card['effective_service_names_list'] is List
        ? (card['effective_service_names_list'] as List)
            .map((e) => e.toString())
            .where((e) => e.isNotEmpty)
            .toList()
        : <String>[];

    int? daysLeft;
    if (end != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      daysLeft =
          DateTime(end.year, end.month, end.day).difference(today).inDays;
    }

    final perRide = <String>[
      if (freeSec > 0) '前 ${(freeSec / 60).round()} 分钟',
      if (freeCent > 0) '${(freeCent / 100).toStringAsFixed(2)} 元',
      if (freeMeter > 0) '前 ${(freeMeter / 1000).toStringAsFixed(1)} 公里',
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.primaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: scheme.onPrimaryContainer),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    name,
                    style: theme.textTheme.titleMedium?.copyWith(
                      color: scheme.onPrimaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (inUse) _Tag(text: '当前抵扣', color: scheme.primary),
              ],
            ),
            if (daysLeft != null) ...[
              const SizedBox(height: 8),
              Text(
                daysLeft > 0
                    ? '剩余 $daysLeft 天'
                    : (daysLeft == 0 ? '今天到期' : '已过期'),
                style: theme.textTheme.headlineSmall?.copyWith(
                  color: scheme.onPrimaryContainer,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            const SizedBox(height: 8),
            if (start != null && end != null)
              Text('有效期：${fmt(start)} 至 ${fmt(end)}'),
            if (perRide.isNotEmpty) Text('每次骑行抵扣${perRide.join('、')}'),
            if (limited && remain != null)
              Text('剩余次数：$remain${total != null ? ' / $total' : ''}')
            else if (tag != null)
              Text(tag),
            if (usedTimes != null) Text('已骑行 $usedTimes 次'),
            if (areas.isNotEmpty) Text('可用区域：${areas.join('、')}'),
            if (payCent != null)
              Text('购买价格：¥${(payCent / 100).toStringAsFixed(2)}'),
          ],
        ),
      ),
    );
  }
}

class _Tag extends StatelessWidget {
  const _Tag({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 12)),
    );
  }
}

class _InfoRow extends StatelessWidget {
  const _InfoRow({required this.label, required this.value, this.trailing});

  final String label;
  final String value;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          SizedBox(
            width: 72,
            child: Text(label,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: SelectableText(value)),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class _CenteredMessage extends StatelessWidget {
  const _CenteredMessage({
    required this.icon,
    required this.text,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String text;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 48, color: Theme.of(context).colorScheme.outline),
            const SizedBox(height: 12),
            Text(text, textAlign: TextAlign.center),
            const SizedBox(height: 16),
            FilledButton(onPressed: onAction, child: Text(actionLabel)),
          ],
        ),
      ),
    );
  }
}
