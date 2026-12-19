import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const String kGithubRepo = 'son9-desi/pos-mobile-app';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const PosMobileApp());
}

class PosMobileApp extends StatelessWidget {
  const PosMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'ThaiPOS มือถือ',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: const Color(0xFF059669),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF059669),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
      home: const PosHomePage(),
    );
  }
}

class Product {
  final String id;
  final String name;
  final String category;
  final double price;
  final double cost;
  int stock;
  final String emoji;

  Product({
    required this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.cost,
    required this.stock,
    required this.emoji,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'price': price,
        'cost': cost,
        'stock': stock,
        'emoji': emoji,
      };

  factory Product.fromJson(Map<String, dynamic> json) => Product(
        id: json['id'] as String,
        name: json['name'] as String,
        category: json['category'] as String,
        price: (json['price'] as num).toDouble(),
        cost: (json['cost'] as num).toDouble(),
        stock: (json['stock'] as num).toInt(),
        emoji: (json['emoji'] as String?) ?? '🛍️',
      );
}

class CartItem {
  final Product product;
  int qty;

  CartItem({required this.product, this.qty = 1});

  double get subtotal => product.price * qty;
  double get totalCost => product.cost * qty;
}

class SaleItem {
  final String name;
  final int qty;
  final double price;
  final double cost;

  SaleItem({
    required this.name,
    required this.qty,
    required this.price,
    required this.cost,
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'qty': qty,
        'price': price,
        'cost': cost,
      };

  factory SaleItem.fromJson(Map<String, dynamic> json) => SaleItem(
        name: json['name'] as String,
        qty: (json['qty'] as num).toInt(),
        price: (json['price'] as num).toDouble(),
        cost: (json['cost'] as num).toDouble(),
      );
}

class SaleOrder {
  final String id;
  final DateTime createdAt;
  final List<SaleItem> items;
  final double subtotal;
  final double discount;
  final double total;
  final double totalCost;
  final String paymentMethod; // 'cash' | 'promptpay'
  final double cashReceived;
  final double change;

  SaleOrder({
    required this.id,
    required this.createdAt,
    required this.items,
    required this.subtotal,
    required this.discount,
    required this.total,
    required this.totalCost,
    required this.paymentMethod,
    required this.cashReceived,
    required this.change,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'createdAt': createdAt.toIso8601String(),
        'items': items.map((e) => e.toJson()).toList(),
        'subtotal': subtotal,
        'discount': discount,
        'total': total,
        'totalCost': totalCost,
        'paymentMethod': paymentMethod,
        'cashReceived': cashReceived,
        'change': change,
      };

  factory SaleOrder.fromJson(Map<String, dynamic> json) => SaleOrder(
        id: json['id'] as String,
        createdAt: DateTime.parse(json['createdAt'] as String),
        items: (json['items'] as List<dynamic>)
            .map((e) => SaleItem.fromJson(e as Map<String, dynamic>))
            .toList(),
        subtotal: (json['subtotal'] as num).toDouble(),
        discount: (json['discount'] as num).toDouble(),
        total: (json['total'] as num).toDouble(),
        totalCost: (json['totalCost'] as num).toDouble(),
        paymentMethod: json['paymentMethod'] as String,
        cashReceived: (json['cashReceived'] as num).toDouble(),
        change: (json['change'] as num).toDouble(),
      );
}

String formatBaht(double amount) {
  final bool isInt = amount == amount.roundToDouble();
  final String fixed = isInt ? amount.toInt().toString() : amount.toStringAsFixed(2);
  final parts = fixed.split('.');
  final intPart = parts[0];
  final buffer = StringBuffer();
  int count = 0;
  for (int i = intPart.length - 1; i >= 0; i--) {
    buffer.write(intPart[i]);
    count++;
    if (count % 3 == 0 && i != 0 && intPart[i - 1] != '-') {
      buffer.write(',');
    }
  }
  final formattedInt = buffer.toString().split('').reversed.join();
  if (parts.length > 1) {
    return '฿$formattedInt.${parts[1]}';
  }
  return '฿$formattedInt';
}

String formatDateTime(DateTime dt) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${two(dt.day)}/${two(dt.month)}/${dt.year} ${two(dt.hour)}:${two(dt.minute)}';
}

bool _isNewerVersion(String remoteTag, String localVersion) {
  List<int> parse(String v) {
    final cleaned = v.trim().replaceFirst(RegExp(r'^[vV]'), '').split('+').first;
    return cleaned
        .split('.')
        .map((part) => int.tryParse(part.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
        .toList();
  }

  final r = parse(remoteTag);
  final l = parse(localVersion);
  final maxLen = r.length > l.length ? r.length : l.length;
  for (int i = 0; i < maxLen; i++) {
    final rv = i < r.length ? r[i] : 0;
    final lv = i < l.length ? l[i] : 0;
    if (rv > lv) return true;
    if (rv < lv) return false;
  }
  return false;
}

class PosHomePage extends StatefulWidget {
  const PosHomePage({super.key});

  @override
  State<PosHomePage> createState() => _PosHomePageState();
}

class _PosHomePageState extends State<PosHomePage> {
  static const String _productsKey = 'pos_products_v1';
  static const String _ordersKey = 'pos_orders_v1';

  int _selectedTab = 0;
  String _selectedCategory = 'ทั้งหมด';
  String _searchQuery = '';
  double _discount = 0;
  String _appVersion = '-';
  bool _checkingUpdate = false;

  List<Product> _products = [];
  List<CartItem> _cart = [];
  List<SaleOrder> _orders = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
    _initVersionAndCheckUpdate();
  }

  Future<void> _initVersionAndCheckUpdate() async {
    try {
      final info = await PackageInfo.fromPlatform();
      if (mounted) {
        setState(() => _appVersion = '${info.version} (${info.buildNumber})');
      }
      await _checkForUpdate(silent: true);
    } catch (_) {}
  }

  Future<void> _checkForUpdate({bool silent = false}) async {
    if (_checkingUpdate) return;
    setState(() => _checkingUpdate = true);

    try {
      final info = await PackageInfo.fromPlatform();
      final uri = Uri.parse('https://api.github.com/repos/$kGithubRepo/releases/latest');
      final res = await http.get(uri, headers: {'Accept': 'application/vnd.github+json'}).timeout(
        const Duration(seconds: 10),
      );

      if (!mounted) return;

      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final tagName = (data['tag_name'] as String?) ?? '';
        final releaseName = (data['name'] as String?) ?? tagName;
        final body = (data['body'] as String?) ?? '';
        final htmlUrl = (data['html_url'] as String?) ?? 'https://github.com/$kGithubRepo/releases/latest';
        String downloadUrl = htmlUrl;

        final assets = data['assets'] as List<dynamic>? ?? [];
        for (final asset in assets) {
          final map = asset as Map<String, dynamic>;
          final name = (map['name'] as String?) ?? '';
          if (name.toLowerCase().endsWith('.apk')) {
            downloadUrl = (map['browser_download_url'] as String?) ?? htmlUrl;
            break;
          }
        }

        if (tagName.isNotEmpty && _isNewerVersion(tagName, info.version)) {
          _showUpdateDialog(
            currentVersion: info.version,
            latestVersion: releaseName,
            notes: body,
            downloadUrl: downloadUrl,
          );
        } else if (!silent) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('แอปเป็นเวอร์ชันล่าสุดแล้ว (v${info.version})')),
          );
        }
      } else if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ยังไม่พบ Release ใหม่บน GitHub')),
        );
      }
    } catch (_) {
      if (!silent && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('ไม่สามารถตรวจสอบอัปเดตได้ กรุณาตรวจสอบอินเทอร์เน็ต')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  void _showUpdateDialog({
    required String currentVersion,
    required String latestVersion,
    required String notes,
    required String downloadUrl,
  }) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.system_update, color: Color(0xFF059669)),
            SizedBox(width: 8),
            Expanded(child: Text('มีเวอร์ชันใหม่พร้อมอัปเดต')),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('เวอร์ชันปัจจุบัน: v$currentVersion'),
              Text(
                'เวอร์ชันใหม่: $latestVersion',
                style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF059669)),
              ),
              if (notes.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                const Text('รายละเอียด:', style: TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(notes.trim(), style: const TextStyle(fontSize: 13)),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ภายหลัง')),
          FilledButton.icon(
            onPressed: () async {
              Navigator.pop(ctx);
              final target = Uri.parse(downloadUrl);
              await launchUrl(target, mode: LaunchMode.externalApplication);
            },
            icon: const Icon(Icons.download),
            label: const Text('ดาวน์โหลด APK'),
          ),
        ],
      ),
    );
  }

  List<Product> _defaultProducts() => [
        Product(id: 'p1', name: 'อเมริกาโน่เย็น', category: 'เครื่องดื่ม', price: 55, cost: 20, stock: 50, emoji: '☕'),
        Product(id: 'p2', name: 'ลาเต้เย็น', category: 'เครื่องดื่ม', price: 65, cost: 25, stock: 45, emoji: '🧋'),
        Product(id: 'p3', name: 'ชาเขียวเย็น', category: 'เครื่องดื่ม', price: 60, cost: 22, stock: 40, emoji: '🍵'),
        Product(id: 'p4', name: 'ชาไทยเย็น', category: 'เครื่องดื่ม', price: 50, cost: 18, stock: 60, emoji: '🧡'),
        Product(id: 'p5', name: 'ครัวซองต์เนยสด', category: 'เบเกอรี่', price: 65, cost: 28, stock: 20, emoji: '🥐'),
        Product(id: 'p6', name: 'เค้กช็อกโกแลต', category: 'เบเกอรี่', price: 85, cost: 35, stock: 15, emoji: '🍰'),
        Product(id: 'p7', name: 'แซนด์วิชแฮมชีส', category: 'อาหาร', price: 59, cost: 26, stock: 25, emoji: '🥪'),
        Product(id: 'p8', name: 'น้ำเปล่า', category: 'เครื่องดื่ม', price: 15, cost: 6, stock: 100, emoji: '💧'),
      ];

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final prodRaw = prefs.getString(_productsKey);
    final orderRaw = prefs.getString(_ordersKey);

    setState(() {
      if (prodRaw != null) {
        final decoded = jsonDecode(prodRaw) as List<dynamic>;
        _products = decoded.map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
      } else {
        _products = _defaultProducts();
      }

      if (orderRaw != null) {
        final decoded = jsonDecode(orderRaw) as List<dynamic>;
        _orders = decoded.map((e) => SaleOrder.fromJson(e as Map<String, dynamic>)).toList();
      }
      _loading = false;
    });
  }

  Future<void> _saveProducts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_productsKey, jsonEncode(_products.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveOrders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ordersKey, jsonEncode(_orders.map((e) => e.toJson()).toList()));
  }

  List<String> get _categories {
    final set = <String>{'ทั้งหมด'};
    for (final p in _products) {
      set.add(p.category);
    }
    return set.toList();
  }

  List<Product> get _filteredProducts {
    return _products.where((p) {
      final matchCat = _selectedCategory == 'ทั้งหมด' || p.category == _selectedCategory;
      final matchSearch = _searchQuery.isEmpty ||
          p.name.toLowerCase().contains(_searchQuery.toLowerCase()) ||
          p.category.toLowerCase().contains(_searchQuery.toLowerCase());
      return matchCat && matchSearch;
    }).toList();
  }

  int get _cartCount => _cart.fold(0, (sum, item) => sum + item.qty);
  double get _cartSubtotal => _cart.fold(0.0, (sum, item) => sum + item.subtotal);
  double get _cartTotal => (_cartSubtotal - _discount).clamp(0, double.infinity);

  void _addToCart(Product product) {
    setState(() {
      final idx = _cart.indexWhere((c) => c.product.id == product.id);
      if (idx >= 0) {
        _cart[idx].qty++;
      } else {
        _cart.add(CartItem(product: product));
      }
    });
  }

  void _updateCartQty(String productId, int delta) {
    setState(() {
      final idx = _cart.indexWhere((c) => c.product.id == productId);
      if (idx < 0) return;
      _cart[idx].qty += delta;
      if (_cart[idx].qty <= 0) {
        _cart.removeAt(idx);
      }
      if (_cart.isEmpty) _discount = 0;
    });
  }

  void _showCartSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            void refresh(VoidCallback fn) {
              setState(fn);
              setSheetState(() {});
            }

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 16,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'ตะกร้าสินค้า ($_cartCount ชิ้น)',
                          style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        if (_cart.isNotEmpty)
                          TextButton(
                            onPressed: () {
                              refresh(() {
                                _cart.clear();
                                _discount = 0;
                              });
                              Navigator.pop(sheetCtx);
                            },
                            child: const Text('ล้างตะกร้า', style: TextStyle(color: Colors.red)),
                          ),
                      ],
                    ),
                    const Divider(),
                    if (_cart.isEmpty)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: Text('ยังไม่มีสินค้าในตะกร้า')),
                      )
                    else
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxHeight: 280),
                        child: ListView.builder(
                          shrinkWrap: true,
                          itemCount: _cart.length,
                          itemBuilder: (_, i) {
                            final item = _cart[i];
                            return ListTile(
                              contentPadding: EdgeInsets.zero,
                              leading: Text(item.product.emoji, style: const TextStyle(fontSize: 26)),
                              title: Text(item.product.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(formatBaht(item.product.price)),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.remove_circle_outline),
                                    onPressed: () => refresh(() => _updateCartQty(item.product.id, -1)),
                                  ),
                                  Text('${item.qty}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                                  IconButton(
                                    icon: const Icon(Icons.add_circle_outline),
                                    onPressed: () => refresh(() => _updateCartQty(item.product.id, 1)),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    if (_cart.isNotEmpty) ...[
                      const Divider(),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('ส่วนลด (บาท)'),
                          SizedBox(
                            width: 110,
                            child: TextFormField(
                              initialValue: _discount > 0 ? _discount.toStringAsFixed(0) : '',
                              keyboardType: const TextInputType.numberWithOptions(decimal: true),
                              textAlign: TextAlign.right,
                              decoration: const InputDecoration(
                                hintText: '0',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                              onChanged: (v) {
                                final parsed = double.tryParse(v) ?? 0;
                                refresh(() => _discount = parsed.clamp(0, _cartSubtotal));
                              },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text('ยอดรวมสุทธิ', style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
                          Text(
                            formatBaht(_cartTotal),
                            style: const TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF059669),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF059669),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                        onPressed: () {
                          Navigator.pop(sheetCtx);
                          _showPaymentDialog();
                        },
                        icon: const Icon(Icons.payments_outlined),
                        label: const Text('ชำระเงิน', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showPaymentDialog() {
    String method = 'cash';
    final total = _cartTotal;
    final cashCtrl = TextEditingController(text: total.toStringAsFixed(0));

    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final received = double.tryParse(cashCtrl.text) ?? 0;
            final change = received - total;

            return AlertDialog(
              title: const Text('เลือกช่องทางชำระเงิน'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Center(
                      child: Text(
                        formatBaht(total),
                        style: const TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF059669),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    SegmentedButton<String>(
                      segments: const [
                        ButtonSegment(value: 'cash', label: Text('เงินสด'), icon: Icon(Icons.money)),
                        ButtonSegment(value: 'promptpay', label: Text('พร้อมเพย์'), icon: Icon(Icons.qr_code)),
                      ],
                      selected: {method},
                      onSelectionChanged: (s) => setDialogState(() => method = s.first),
                    ),
                    const SizedBox(height: 16),
                    if (method == 'cash') ...[
                      TextField(
                        controller: cashCtrl,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: const InputDecoration(
                          labelText: 'รับเงินมา (บาท)',
                          border: OutlineInputBorder(),
                        ),
                        onChanged: (_) => setDialogState(() {}),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        children: [total, 100.0, 500.0, 1000.0]
                            .where((v) => v >= total)
                            .toSet()
                            .map(
                              (v) => ActionChip(
                                label: Text(v == total ? 'พอดี' : formatBaht(v)),
                                onPressed: () {
                                  cashCtrl.text = v.toStringAsFixed(0);
                                  setDialogState(() {});
                                },
                              ),
                            )
                            .toList(),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        change >= 0 ? 'เงินทอน: ${formatBaht(change)}' : 'เงินไม่พออีก ${formatBaht(-change)}',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: change >= 0 ? const Color(0xFF059669) : Colors.red,
                        ),
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(20),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: const Color(0xFFBFDBFE)),
                        ),
                        child: const Column(
                          children: [
                            Icon(Icons.qr_code_2, size: 110, color: Color(0xFF1D4ED8)),
                            SizedBox(height: 8),
                            Text('PromptPay QR', style: TextStyle(fontWeight: FontWeight.bold)),
                            Text('ตรวจสอบยอดเงินก่อนกดยืนยัน', style: TextStyle(fontSize: 12, color: Colors.black54)),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dialogCtx),
                  child: const Text('ยกเลิก'),
                ),
                FilledButton(
                  onPressed: (method == 'cash' && change < 0)
                      ? null
                      : () {
                          Navigator.pop(dialogCtx);
                          _completeOrder(
                            method: method,
                            cashReceived: method == 'cash' ? received : total,
                            change: method == 'cash' ? change : 0,
                          );
                        },
                  child: const Text('ยืนยันการขาย'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _completeOrder({
    required String method,
    required double cashReceived,
    required double change,
  }) async {
    final now = DateTime.now();
    final orderId = 'ORD-${now.millisecondsSinceEpoch.toString().substring(7)}';
    final saleItems = _cart
        .map((c) => SaleItem(
              name: c.product.name,
              qty: c.qty,
              price: c.product.price,
              cost: c.product.cost,
            ))
        .toList();
    final totalCost = _cart.fold(0.0, (sum, c) => sum + c.totalCost);

    final order = SaleOrder(
      id: orderId,
      createdAt: now,
      items: saleItems,
      subtotal: _cartSubtotal,
      discount: _discount,
      total: _cartTotal,
      totalCost: totalCost,
      paymentMethod: method,
      cashReceived: cashReceived,
      change: change,
    );

    setState(() {
      for (final item in _cart) {
        final idx = _products.indexWhere((p) => p.id == item.product.id);
        if (idx >= 0) {
          _products[idx].stock = (_products[idx].stock - item.qty).clamp(0, 999999);
        }
      }
      _orders.insert(0, order);
      _cart.clear();
      _discount = 0;
    });

    await _saveProducts();
    await _saveOrders();

    if (mounted) {
      _showReceiptDialog(order);
    }
  }

  void _showReceiptDialog(SaleOrder order) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(Icons.check_circle, color: Color(0xFF059669)),
            const SizedBox(width: 8),
            Expanded(child: Text('ใบเสร็จ ${order.id}', style: const TextStyle(fontSize: 17))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('วันที่: ${formatDateTime(order.createdAt)}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
              const Divider(),
              ...order.items.map(
                (item) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Expanded(child: Text('${item.name} x${item.qty}')),
                      Text(formatBaht(item.price * item.qty)),
                    ],
                  ),
                ),
              ),
              const Divider(),
              if (order.discount > 0)
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [const Text('ส่วนลด'), Text('-${formatBaht(order.discount)}')],
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('ยอดสุทธิ', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                  Text(formatBaht(order.total), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF059669))),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                order.paymentMethod == 'cash'
                    ? 'ชำระโดย: เงินสด (รับ ${formatBaht(order.cashReceived)} / ทอน ${formatBaht(order.change)})'
                    : 'ชำระโดย: โอน / พร้อมเพย์',
                style: const TextStyle(fontSize: 12, color: Colors.black54),
              ),
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('ปิด'),
          ),
        ],
      ),
    );
  }

  void _showProductForm({Product? existing}) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final catCtrl = TextEditingController(text: existing?.category ?? 'เครื่องดื่ม');
    final priceCtrl = TextEditingController(text: existing != null ? existing.price.toStringAsFixed(0) : '');
    final costCtrl = TextEditingController(text: existing != null ? existing.cost.toStringAsFixed(0) : '');
    final stockCtrl = TextEditingController(text: existing != null ? existing.stock.toString() : '20');
    final emojiCtrl = TextEditingController(text: existing?.emoji ?? '☕');

    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(existing == null ? 'เพิ่มสินค้าใหม่' : 'แก้ไขสินค้า'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'ชื่อสินค้า')),
              TextField(controller: catCtrl, decoration: const InputDecoration(labelText: 'หมวดหมู่')),
              TextField(controller: priceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'ราคาขาย (บาท)')),
              TextField(controller: costCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'ต้นทุน (บาท)')),
              TextField(controller: stockCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'สต็อก')),
              TextField(controller: emojiCtrl, decoration: const InputDecoration(labelText: 'ไอคอน Emoji')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
          FilledButton(
            onPressed: () async {
              final name = nameCtrl.text.trim();
              final price = double.tryParse(priceCtrl.text) ?? 0;
              if (name.isEmpty || price <= 0) return;

              final prod = Product(
                id: existing?.id ?? 'p${DateTime.now().millisecondsSinceEpoch}',
                name: name,
                category: catCtrl.text.trim().isEmpty ? 'ทั่วไป' : catCtrl.text.trim(),
                price: price,
                cost: double.tryParse(costCtrl.text) ?? 0,
                stock: int.tryParse(stockCtrl.text) ?? 0,
                emoji: emojiCtrl.text.trim().isEmpty ? '🛍️' : emojiCtrl.text.trim(),
              );

              setState(() {
                if (existing == null) {
                  _products.add(prod);
                } else {
                  final idx = _products.indexWhere((p) => p.id == existing.id);
                  if (idx >= 0) _products[idx] = prod;
                }
              });
              await _saveProducts();
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('บันทึก'),
          ),
        ],
      ),
    );
  }

  Widget _buildPosTab() {
    final items = _filteredProducts;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 6),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'ค้นหาสินค้า...',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 12),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
        ),
        SizedBox(
          height: 44,
          child: ListView.separated(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            scrollDirection: Axis.horizontal,
            itemCount: _categories.length,
            separatorBuilder: (_, __) => const SizedBox(width: 8),
            itemBuilder: (_, i) {
              final cat = _categories[i];
              final selected = cat == _selectedCategory;
              return ChoiceChip(
                label: Text(cat),
                selected: selected,
                onSelected: (_) => setState(() => _selectedCategory = cat),
              );
            },
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 92),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              childAspectRatio: 1.05,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: items.length,
            itemBuilder: (_, i) {
              final p = items[i];
              final inCart = _cart.where((c) => c.product.id == p.id).fold(0, (s, c) => s + c.qty);
              return InkWell(
                onTap: () => _addToCart(p),
                borderRadius: BorderRadius.circular(16),
                child: Ink(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: inCart > 0 ? const Color(0xFF059669) : const Color(0xFFE2E8F0),
                      width: inCart > 0 ? 2 : 1,
                    ),
                  ),
                  child: Stack(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(p.emoji, style: const TextStyle(fontSize: 32)),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.name,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      formatBaht(p.price),
                                      style: const TextStyle(
                                        color: Color(0xFF059669),
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                    ),
                                    Text(
                                      'คงเหลือ ${p.stock}',
                                      style: const TextStyle(fontSize: 11, color: Colors.black45),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      if (inCart > 0)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: CircleAvatar(
                            radius: 13,
                            backgroundColor: const Color(0xFF059669),
                            child: Text(
                              '$inCart',
                              style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildProductsTab() {
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 88),
      itemCount: _products.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final p = _products[i];
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: Text(p.emoji, style: const TextStyle(fontSize: 28)),
            title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text('${p.category} • ทุน ${formatBaht(p.cost)} • สต็อก ${p.stock}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(formatBaht(p.price), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF059669))),
                IconButton(icon: const Icon(Icons.edit_outlined), onPressed: () => _showProductForm(existing: p)),
                IconButton(
                  icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                  onPressed: () async {
                    setState(() => _products.removeWhere((item) => item.id == p.id));
                    await _saveProducts();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildOrdersTab() {
    if (_orders.isEmpty) {
      return const Center(child: Text('ยังไม่มีประวัติการขาย'));
    }
    return ListView.separated(
      padding: const EdgeInsets.all(12),
      itemCount: _orders.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final o = _orders[i];
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: const Color(0xFFD1FAE5),
              child: Icon(
                o.paymentMethod == 'cash' ? Icons.payments : Icons.qr_code,
                color: const Color(0xFF059669),
              ),
            ),
            title: Text(o.id, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${formatDateTime(o.createdAt)} • ${o.items.length} รายการ'),
            trailing: Text(
              formatBaht(o.total),
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF059669)),
            ),
            onTap: () => _showReceiptDialog(o),
          ),
        );
      },
    );
  }

  Widget _buildDashboardTab() {
    final totalRevenue = _orders.fold(0.0, (s, o) => s + o.total);
    final totalCost = _orders.fold(0.0, (s, o) => s + o.totalCost);
    final totalProfit = totalRevenue - totalCost;
    final cashTotal = _orders.where((o) => o.paymentMethod == 'cash').fold(0.0, (s, o) => s + o.total);
    final qrTotal = _orders.where((o) => o.paymentMethod == 'promptpay').fold(0.0, (s, o) => s + o.total);

    Widget statCard(String title, String value, IconData icon, Color color) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 8),
              Text(title, style: const TextStyle(color: Colors.black54, fontSize: 13)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.25,
          children: [
            statCard('ยอดขายรวม', formatBaht(totalRevenue), Icons.attach_money, const Color(0xFF059669)),
            statCard('จำนวนบิล', '${_orders.length} บิล', Icons.receipt_long, const Color(0xFF2563EB)),
            statCard('กำไรเบื้องต้น', formatBaht(totalProfit), Icons.trending_up, const Color(0xFF7C3AED)),
            statCard(
              'เฉลี่ยต่อบิล',
              formatBaht(_orders.isEmpty ? 0 : totalRevenue / _orders.length),
              Icons.analytics_outlined,
              const Color(0xFFD97706),
            ),
          ],
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('ยอดแยกตามช่องทางชำระเงิน', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [const Text('เงินสด'), Text(formatBaht(cashTotal), style: const TextStyle(fontWeight: FontWeight.bold))],
                ),
                const SizedBox(height: 6),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [const Text('โอน / พร้อมเพย์'), Text(formatBaht(qrTotal), style: const TextStyle(fontWeight: FontWeight.bold))],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.system_update, color: Color(0xFF059669)),
            title: const Text('เวอร์ชันแอป'),
            subtitle: Text('ThaiPOS v$_appVersion'),
            trailing: TextButton(
              onPressed: _checkingUpdate ? null : () => _checkForUpdate(silent: false),
              child: Text(_checkingUpdate ? 'กำลังเช็ก...' : 'เช็กอัปเดต'),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['ขายหน้าร้าน (POS)', 'จัดการสินค้า', 'ประวัติบิล', 'สรุปยอดขาย'];
    final pages = [_buildPosTab(), _buildProductsTab(), _buildOrdersTab(), _buildDashboardTab()];

    return Scaffold(
      appBar: AppBar(
        title: Text(titles[_selectedTab]),
        actions: [
          IconButton(
            tooltip: 'เช็กอัปเดตแอป',
            onPressed: _checkingUpdate ? null : () => _checkForUpdate(silent: false),
            icon: _checkingUpdate
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  )
                : const Icon(Icons.system_update_outlined),
          ),
        ],
      ),
      body: _loading ? const Center(child: CircularProgressIndicator()) : pages[_selectedTab],
      floatingActionButton: _selectedTab == 0 && _cartCount > 0
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF059669),
              foregroundColor: Colors.white,
              onPressed: _showCartSheet,
              icon: const Icon(Icons.shopping_cart),
              label: Text('ตะกร้า ($_cartCount) • ${formatBaht(_cartTotal)}'),
            )
          : _selectedTab == 1
              ? FloatingActionButton.extended(
                  backgroundColor: const Color(0xFF059669),
                  foregroundColor: Colors.white,
                  onPressed: () => _showProductForm(),
                  icon: const Icon(Icons.add),
                  label: const Text('เพิ่มสินค้า'),
                )
              : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: _selectedTab,
        onDestinationSelected: (i) => setState(() => _selectedTab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.point_of_sale), label: 'ขายสินค้า'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'สินค้า'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'ประวัติ'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: 'สรุปยอด'),
        ],
      ),
    );
  }
}
