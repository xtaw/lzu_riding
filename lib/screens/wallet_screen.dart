import 'dart:convert';

import 'package:flutter/material.dart';

import '../services/xiaoan_api.dart';

class WalletScreen extends StatefulWidget {
  const WalletScreen({super.key, this.pin, this.serviceId});

  final String? pin;
  final String? serviceId;

  @override
  State<WalletScreen> createState() => _WalletScreenState();
}

class _WalletScreenState extends State<WalletScreen> {
  static const String _miniProgramName = '风潮出行';

  final _api = XiaoanApi();

  bool _loading = true;
  String? _error;

  num? _balance;
  String? _balanceError;

  List<Map<String, dynamic>> _cards = [];
  String? _cardsError;
  int? _ownedCount;
  num? _maxCards;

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

    var pin = widget.pin ?? '';
    var serviceId = widget.serviceId ?? '';
    if (pin.isEmpty || serviceId.isEmpty) {
      try {
        final person = await _api.getPersonInfo();
        pin = _str(person['pin']) ?? await _api.getStoredPin() ?? '';
        serviceId = _str(person['serviceId']) ?? '';
      } catch (e) {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = '获取账号信息失败：${_errText(e)}';
        });
        return;
      }
    }
    if (pin.isEmpty || serviceId.isEmpty) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = '账号信息里缺少 pin 或服务区，无法查询';
      });
      return;
    }

    num? balance;
    String? balanceError;
    var cards = <Map<String, dynamic>>[];
    String? cardsError;
    int? owned;
    num? maxCards;

    Future<void> loadBalance() async {
      try {
        final account =
            await _api.getUserAccount(pin: pin, serviceId: serviceId);
        final wallet = account['user_wallet'];
        balance = wallet is Map ? _num(wallet['balance']) : null;
      } catch (e) {
        balanceError = _errText(e);
      }
    }

    Future<void> loadCards() async {
      try {
        cards = await _api.getRidingCardConfigs(serviceId);
      } catch (e) {
        cardsError = _errText(e);
      }
    }

    Future<void> loadLimit() async {
      try {
        final rule = await _api.getRidingCardRule(serviceId);
        maxCards = _num(rule['max_num']);
      } catch (_) {}
      try {
        final mine =
            await _api.getUserRidingCards(pin: pin, serviceId: serviceId);
        final used = mine['used'];
        owned = used is List ? used.length : null;
      } catch (_) {}
    }

    await Future.wait([loadBalance(), loadCards(), loadLimit()]);

    if (!mounted) return;
    setState(() {
      _balance = balance;
      _balanceError = balanceError;
      _cards = cards;
      _cardsError = cardsError;
      _ownedCount = owned;
      _maxCards = maxCards;
      _loading = false;
    });
  }

  static String _errText(Object e) =>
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

  static String _yuan(num cents) {
    final y = cents / 100;
    return y == y.roundToDouble() ? y.toStringAsFixed(0) : y.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('余额与骑行卡'),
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
    final theme = Theme.of(context);
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.error_outline,
                  size: 48, color: theme.colorScheme.outline),
              const SizedBox(height: 12),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              FilledButton(onPressed: _load, child: const Text('重试')),
            ],
          ),
        ),
      );
    }
    final limitText = [
      if (_ownedCount != null) '已持有 $_ownedCount 张有效骑行卡',
      if (_maxCards != null) '最多可同时持有 $_maxCards 张',
    ].join('，');
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: Icon(Icons.account_balance_wallet_outlined,
                  color: theme.colorScheme.primary),
              title: const Text('当前余额'),
              subtitle: _balanceError != null
                  ? Text('查询失败：$_balanceError',
                      style: TextStyle(color: theme.colorScheme.error))
                  : (_balance != null && _balance! < 0
                      ? Text('有 ${(-_balance! / 100).toStringAsFixed(2)} 元欠款',
                          style: TextStyle(color: theme.colorScheme.error))
                      : null),
              trailing: _balance == null
                  ? null
                  : Text(
                      '¥${(_balance! / 100).toStringAsFixed(2)}',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: _balance! < 0 ? theme.colorScheme.error : null,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
            ),
          ),
          const SizedBox(height: 12),
          const _PayNotice(miniProgramName: _miniProgramName),
          const SizedBox(height: 16),
          Text('可购买的骑行卡', style: theme.textTheme.titleMedium),
          if (limitText.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(limitText,
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
            ),
          const SizedBox(height: 12),
          if (_cardsError != null)
            Text('骑行卡列表获取失败：$_cardsError',
                style: TextStyle(color: theme.colorScheme.error))
          else if (_cards.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 32),
              child: Center(child: Text('当前服务区暂无可购买的骑行卡')),
            )
          else
            ..._cards.map((c) => Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: _CardOfferTile(
                    card: c,
                    onTap: () => _showCardDetail(c),
                  ),
                )),
        ],
      ),
    );
  }

  Future<void> _showCardDetail(Map<String, dynamic> card) async {
    final id = _CardInfo.idOf(card);
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (ctx) => _CardDetailSheet(
        card: card,
        loadDetail:
            id == null ? null : () => _api.getRidingCardConfigDetail(id),
      ),
    );
  }
}

class _CardInfo {
  _CardInfo(this.raw);

  final Map<String, dynamic> raw;

  static String? _s(dynamic v) => _WalletScreenState._str(v);
  static num? _n(dynamic v) => _WalletScreenState._num(v);

  static String? idOf(Map<String, dynamic> c) =>
      _s(c['card_id']) ??
      _s(c['cardId']) ??
      _s(c['riding_card_config_id']) ??
      _s(c['id']);

  String get name => _s(raw['name']) ?? _s(raw['card_name']) ?? '骑行卡';

  num? get price =>
      _n(raw['current_cost']) ??
      _n(raw['present_price']) ??
      _n(raw['pay_money']);

  num? get originPrice => _n(raw['origin_cost']) ?? _n(raw['original_price']);

  num? get lowCost => _n(raw['low_cost']);

  String? get promotionTag => _s(raw['promotion_tag']);

  String? get imageUrl {
    final u = _s(raw['image_url']);
    return u != null && u.startsWith('http') ? u : null;
  }

  String? get cardTime {
    final t = _s(raw['card_time']);
    if (t != null) return num.tryParse(t) != null ? '$t 天' : t;
    final d = _n(raw['valid_day']);
    return d == null ? null : '$d 天';
  }

  List<String> get tags => (_s(raw['description_tag']) ?? '')
      .split(RegExp(r'[;；]'))
      .map((e) => e.trim())
      .where((e) => e.isNotEmpty)
      .toList();

  List<String> get areas {
    for (final k in const [
      'effective_service_names',
      'effective_service_names_list',
    ]) {
      final v = raw[k];
      if (v is List) {
        final list = v
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        if (list.isNotEmpty) return list;
      } else if (_s(v) != null) {
        return _s(v)!
            .split(RegExp(r'[,，;；]'))
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty)
            .toList();
      }
    }
    return const [];
  }

  List<String> get perRide {
    final sec = _n(raw['free_time_second']) ?? 0;
    final cent = _n(raw['free_money_cent']) ?? 0;
    final meter = _n(raw['free_distance_meter']) ?? 0;
    return [
      if (sec > 0) '前 ${(sec / 60).round()} 分钟',
      if (cent > 0) '${(cent / 100).toStringAsFixed(2)} 元',
      if (meter > 0) '前 ${(meter / 1000).toStringAsFixed(1)} 公里',
    ];
  }

  bool get onSale {
    final state = _n(raw['state']) ?? _n(raw['enable']);
    if (state != null && state != 1) return false;
    if (raw['can_buy'] == false) return false;
    return true;
  }

  String? get detailText {
    var html = _s(raw['detail_info']);
    if (html == null) return null;
    if (!html.contains('<') &&
        html.length > 16 &&
        RegExp(r'^[A-Za-z0-9+/=\s]+$').hasMatch(html)) {
      try {
        final decoded =
            utf8.decode(base64.decode(html.replaceAll(RegExp(r'\s'), '')));
        if (decoded.contains('<')) html = decoded;
      } catch (_) {}
    }
    final text = html!
        .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'</(p|div|li|h\d|tr)>', caseSensitive: false), '\n')
        .replaceAll(RegExp(r'<li[^>]*>', caseSensitive: false), '• ')
        .replaceAll(RegExp(r'<[^>]+>'), '')
        .replaceAll('&nbsp;', ' ')
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&amp;', '&')
        .split('\n')
        .map((l) => l.trim())
        .join('\n')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
    return text.isEmpty ? null : text;
  }
}

class _CardOfferTile extends StatelessWidget {
  const _CardOfferTile({required this.card, required this.onTap});

  final Map<String, dynamic> card;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = _CardInfo(card);
    final price = info.price;
    final origin = info.originPrice;
    final yuan = _WalletScreenState._yuan;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(info.name,
                              style: theme.textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600)),
                        ),
                        if (info.promotionTag != null) ...[
                          const SizedBox(width: 6),
                          _Chip(text: info.promotionTag!, color: scheme.error),
                        ],
                        if (!info.onSale) ...[
                          const SizedBox(width: 6),
                          _Chip(text: '暂不可购买', color: scheme.outline),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (info.cardTime != null)
                      Text('有效期 ${info.cardTime}',
                          style: theme.textTheme.bodySmall),
                    if (info.tags.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: info.tags
                            .map((t) => _Chip(text: t, color: scheme.primary))
                            .toList(),
                      ),
                    ],
                    if (info.areas.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text('可用区域：${info.areas.join('、')}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  if (price != null)
                    Text('¥${yuan(price)}',
                        style: theme.textTheme.titleLarge?.copyWith(
                            color: scheme.error, fontWeight: FontWeight.w700)),
                  if (origin != null && price != null && origin > price)
                    Text('¥${yuan(origin)}',
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: scheme.outline,
                          decoration: TextDecoration.lineThrough,
                        )),
                  const SizedBox(height: 4),
                  Text('查看详情',
                      style: theme.textTheme.labelSmall
                          ?.copyWith(color: scheme.primary)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardDetailSheet extends StatefulWidget {
  const _CardDetailSheet({
    required this.card,
    required this.loadDetail,
  });

  final Map<String, dynamic> card;
  final Future<Map<String, dynamic>> Function()? loadDetail;

  @override
  State<_CardDetailSheet> createState() => _CardDetailSheetState();
}

class _CardDetailSheetState extends State<_CardDetailSheet> {
  late Map<String, dynamic> _data = widget.card;
  bool _loading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _fetch();
  }

  Future<void> _fetch() async {
    final load = widget.loadDetail;
    if (load == null) return;
    setState(() => _loading = true);
    try {
      final detail = await load();
      if (!mounted) return;
      setState(() {
        if (detail.isNotEmpty) _data = {...widget.card, ...detail};
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = _WalletScreenState._errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final info = _CardInfo(_data);
    final yuan = _WalletScreenState._yuan;
    final price = info.price;
    final origin = info.originPrice;
    final detail = info.detailText;

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.75,
      minChildSize: 0.4,
      maxChildSize: 0.95,
      builder: (context, controller) => Column(
        children: [
          Expanded(
            child: ListView(
              controller: controller,
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
              children: [
                if (info.imageUrl != null)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.network(
                        info.imageUrl!,
                        height: 140,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                      ),
                    ),
                  ),
                Text(info.name,
                    style: theme.textTheme.headlineSmall
                        ?.copyWith(fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.baseline,
                  textBaseline: TextBaseline.alphabetic,
                  children: [
                    if (price != null)
                      Text('¥${yuan(price)}',
                          style: theme.textTheme.headlineMedium?.copyWith(
                              color: scheme.error,
                              fontWeight: FontWeight.w700)),
                    if (origin != null && price != null && origin > price) ...[
                      const SizedBox(width: 8),
                      Text('¥${yuan(origin)}',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            color: scheme.outline,
                            decoration: TextDecoration.lineThrough,
                          )),
                      const SizedBox(width: 8),
                      Text('立省 ¥${yuan(origin - price)}',
                          style: theme.textTheme.bodyMedium
                              ?.copyWith(color: scheme.error)),
                    ],
                  ],
                ),
                if (info.promotionTag != null || (info.lowCost ?? 0) > 0) ...[
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    children: [
                      if (info.promotionTag != null)
                        _Chip(text: info.promotionTag!, color: scheme.error),
                      if ((info.lowCost ?? 0) > 0)
                        _Chip(
                            text: '低至 ¥${yuan(info.lowCost!)}',
                            color: scheme.error),
                    ],
                  ),
                ],
                const Divider(height: 28),
                if (info.cardTime != null)
                  _DetailRow(label: '有效期', value: info.cardTime!),
                if (info.perRide.isNotEmpty)
                  _DetailRow(
                      label: '每次骑行', value: '抵扣${info.perRide.join('、')}'),
                if (info.tags.isNotEmpty)
                  _DetailRow(label: '权益', value: info.tags.join('\n')),
                if (info.areas.isNotEmpty)
                  _DetailRow(label: '可用区域', value: info.areas.join('、')),
                if (_loading)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                if (_error != null && detail == null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text('详细介绍获取失败：$_error',
                        style: TextStyle(color: scheme.error)),
                  ),
                if (detail != null) ...[
                  const SizedBox(height: 8),
                  Text('详细介绍', style: theme.textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(detail,
                      style: theme.textTheme.bodyMedium?.copyWith(height: 1.5)),
                ],
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Text(
                info.onSale
                    ? '请到微信「${_WalletScreenState._miniProgramName}」小程序购买这张卡'
                    : '这张卡当前不可购买',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PayNotice extends StatelessWidget {
  const _PayNotice({required this.miniProgramName});

  final String miniProgramName;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.errorContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: DefaultTextStyle.merge(
        style: TextStyle(color: scheme.onErrorContainer),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.block, size: 20, color: scheme.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '本应用无法充值或购买骑行卡',
                    style: theme.textTheme.titleSmall?.copyWith(
                      color: scheme.onErrorContainer,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text('请到微信「$miniProgramName」小程序里充值或购买骑行卡，买好后回到这里下拉刷新即可看到。'),
            const SizedBox(height: 8),
            Text(
              '原因：官方服务端只提供微信小程序支付渠道。下单时要带上小程序登录后才有的微信身份（openid），'
              '下单返回的支付参数也只能由微信小程序调起微信支付。本应用不在微信里运行，拿不到这个身份，也调不起支付。',
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onErrorContainer),
            ),
          ],
        ),
      ),
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text, required this.color});

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
      decoration: BoxDecoration(
        border: Border.all(color: color),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(text, style: TextStyle(color: color, fontSize: 11)),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 72,
            child: Text(label,
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
  }
}
