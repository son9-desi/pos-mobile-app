import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:image_picker/image_picker.dart';
import 'package:open_filex/open_filex.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:flutter_blue_plus/flutter_blue_plus.dart' as fbp;
import 'package:print_bluetooth_thermal/print_bluetooth_thermal.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:workmanager/workmanager.dart';

const String kGithubRepo = 'son9-desi/pos-mobile-releases';

const String kBgUpdateTask = 'thaipos_bg_update_check';
const String kBgDailyClosingTask = 'thaipos_daily_closing';

int _compareSemverBg(String a, String b) {
  final pa = a.split('.').map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  final pb = b.split('.').map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
  for (int i = 0; i < 3; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

Future<void> _showBgNotification(String title, String body, int id) async {
  try {
    final plugin = FlutterLocalNotificationsPlugin();
    const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
    await plugin.initialize(const InitializationSettings(android: androidInit));
    const details = AndroidNotificationDetails(
      'thaipos_alerts',
      'ThaiPOS แจ้งเตือน',
      channelDescription: 'แจ้งเตือนอัปเดตเวอร์ชันใหม่และสรุปยอดปิดร้าน',
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
    );
    await plugin.show(id, title, body, const NotificationDetails(android: details));
  } catch (_) {}
}

@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, inputData) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (task == kBgUpdateTask) {
        final res = await http
            .get(Uri.parse('https://api.github.com/repos/$kGithubRepo/releases/latest'))
            .timeout(const Duration(seconds: 12));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final tag = (data['tag_name'] as String?) ?? '';
          final latest = tag.startsWith('v') ? tag.substring(1) : tag;
          final info = await PackageInfo.fromPlatform();
          final notifiedKey = 'bg_notified_tag_$tag';
          if (latest.isNotEmpty &&
              _compareSemverBg(latest, info.version) > 0 &&
              !(prefs.getBool(notifiedKey) ?? false)) {
            await prefs.setBool(notifiedKey, true);
            await _showBgNotification(
              'ThaiPOS มีอัปเดตใหม่ v$latest',
              'แตะเพื่อเปิดแอปและดาวน์โหลดอัปเดตเวอร์ชันล่าสุด',
              1002,
            );
          }
        }
      } else if (task == kBgDailyClosingTask) {
        final enabled = prefs.getBool('daily_closing_enabled') ?? false;
        final targetHour = prefs.getInt('daily_closing_hour') ?? 21;
        final now = DateTime.now();
        final dayKey = 'daily_closing_sent_${now.year}_${now.month}_${now.day}';
        if (enabled && now.hour >= targetHour && !(prefs.getBool(dayKey) ?? false)) {
          double revenue = 0;
          double cost = 0;
          int count = 0;
          final orderRaw = prefs.getString('pos_orders_v1');
          if (orderRaw != null) {
            final list = jsonDecode(orderRaw) as List<dynamic>;
            for (final raw in list) {
              final m = raw as Map<String, dynamic>;
              if ((m['isVoided'] as bool?) ?? false) continue;
              final dt = DateTime.tryParse((m['createdAt'] as String?) ?? '');
              if (dt != null && dt.year == now.year && dt.month == now.month && dt.day == now.day) {
                revenue += (m['total'] as num?)?.toDouble() ?? 0;
                cost += (m['totalCost'] as num?)?.toDouble() ?? 0;
                count++;
              }
            }
          }
          double expenses = 0;
          final expRaw = prefs.getString('pos_expenses_v1');
          if (expRaw != null) {
            final list = jsonDecode(expRaw) as List<dynamic>;
            for (final raw in list) {
              final m = raw as Map<String, dynamic>;
              final dt = DateTime.tryParse((m['createdAt'] as String?) ?? '');
              if (dt != null && dt.year == now.year && dt.month == now.month && dt.day == now.day) {
                expenses += (m['amount'] as num?)?.toDouble() ?? 0;
              }
            }
          }
          final net = revenue - cost - expenses;
          await prefs.setBool(dayKey, true);
          await _showBgNotification(
            'สรุปยอดปิดร้านวันนี้ ($count บิล)',
            'ยอดขาย ${revenue.toStringAsFixed(0)} บ. | กำไรสุทธิ ${net.toStringAsFixed(0)} บ.',
            3001,
          );
        }
      }
    } catch (_) {}
    return Future.value(true);
  });
}

@pragma('vm:entry-point')
Future<void> _firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await Firebase.initializeApp();
    final title = message.notification?.title ?? (message.data['title']?.toString() ?? 'ThaiPOS มีอัปเดตใหม่');
    final body = message.notification?.body ?? (message.data['body']?.toString() ?? 'แตะเพื่อเปิดแอปและดาวน์โหลดเวอร์ชันล่าสุด');
    await _showBgNotification(title, body, 2001);
  } catch (_) {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp();
    FirebaseMessaging.onBackgroundMessage(_firebaseMessagingBackgroundHandler);
  } catch (_) {}
  try {
    await Workmanager().initialize(callbackDispatcher);
    await Workmanager().registerPeriodicTask(
      'thaipos_update_periodic',
      kBgUpdateTask,
      frequency: const Duration(hours: 6),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
    await Workmanager().registerPeriodicTask(
      'thaipos_closing_periodic',
      kBgDailyClosingTask,
      frequency: const Duration(hours: 1),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.keep,
    );
  } catch (_) {}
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
          seedColor: const Color(0xFF2563EB),
          brightness: Brightness.light,
        ),
        scaffoldBackgroundColor: const Color(0xFFF8FAFC),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF2563EB),
          foregroundColor: Colors.white,
          elevation: 0,
        ),
      ),
      home: const PosSplashScreen(),
    );
  }
}

class PosSplashScreen extends StatefulWidget {
  const PosSplashScreen({super.key});

  @override
  State<PosSplashScreen> createState() => _PosSplashScreenState();
}

class _PosSplashScreenState extends State<PosSplashScreen> {
  String _status = 'กำลังเตรียมระบบขายหน้าร้าน...';

  @override
  void initState() {
    super.initState();
    _boot();
  }

  Future<void> _boot() async {
    await Future<void>.delayed(const Duration(milliseconds: 550));
    if (!mounted) return;
    setState(() => _status = 'กำลังโหลดการตั้งค่าเครื่องพิมพ์ & ข้อมูลร้าน...');
    await Future<void>.delayed(const Duration(milliseconds: 700));
    if (!mounted) return;
    Navigator.of(context).pushReplacement(
      PageRouteBuilder(
        transitionDuration: const Duration(milliseconds: 420),
        pageBuilder: (_, __, ___) => const PosHomePage(),
        transitionsBuilder: (_, anim, __, child) => FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Container(
        width: double.infinity,
        height: double.infinity,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFF0EA5E9),
              Color(0xFF2563EB),
              Color(0xFF6366F1),
            ],
          ),
        ),
        child: SafeArea(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 112,
                height: 112,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(28),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.22),
                      blurRadius: 24,
                      offset: const Offset(0, 10),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: Image.asset(
                    'assets/icon/app_icon_rounded_1024.png',
                    fit: BoxFit.cover,
                    errorBuilder: (_, __, ___) => Container(
                      color: Colors.white24,
                      child: const Icon(Icons.point_of_sale, color: Colors.white, size: 52),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              const Text(
                'ThaiPOS มือถือ',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 28,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'ระบบขายหน้าร้านอัจฉริยะ',
                style: TextStyle(
                  color: Colors.white.withOpacity(0.88),
                  fontSize: 15,
                ),
              ),
              const SizedBox(height: 36),
              const SizedBox(
                width: 180,
                child: ClipRRect(
                  borderRadius: BorderRadius.all(Radius.circular(99)),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    backgroundColor: Colors.white24,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                _status,
                style: TextStyle(
                  color: Colors.white.withOpacity(0.85),
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class ToppingOption {
  final String id;
  final String name;
  final double price;

  ToppingOption({
    required this.id,
    required this.name,
    required this.price,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'price': price,
      };

  factory ToppingOption.fromJson(Map<String, dynamic> json) => ToppingOption(
        id: json['id'] as String,
        name: json['name'] as String,
        price: (json['price'] as num).toDouble(),
      );
}

class Product {
  final String id;
  final String name;
  final String category;
  final double price;
  final double cost;
  int stock;
  final String emoji;
  final String imageBase64;
  final bool isByWeight;
  final String weightUnit; // 'kg' | 'ขีด' | 'g'

  Product({
    required this.id,
    required this.name,
    required this.category,
    required this.price,
    required this.cost,
    required this.stock,
    required this.emoji,
    this.imageBase64 = '',
    this.isByWeight = false,
    this.weightUnit = 'kg',
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'category': category,
        'price': price,
        'cost': cost,
        'stock': stock,
        'emoji': emoji,
        'imageBase64': imageBase64,
        'isByWeight': isByWeight,
        'weightUnit': weightUnit,
      };

  factory Product.fromJson(Map<String, dynamic> json) => Product(
        id: json['id'] as String,
        name: json['name'] as String,
        category: json['category'] as String,
        price: (json['price'] as num).toDouble(),
        cost: (json['cost'] as num).toDouble(),
        stock: (json['stock'] as num).toInt(),
        emoji: (json['emoji'] as String?) ?? '🛍️',
        imageBase64: (json['imageBase64'] as String?) ?? '',
        isByWeight: (json['isByWeight'] as bool?) ?? false,
        weightUnit: (json['weightUnit'] as String?) ?? 'kg',
      );
}

class CartItem {
  final String lineId;
  final Product product;
  int qty;
  final List<ToppingOption> toppings;
  final String note;

  CartItem({
    required this.lineId,
    required this.product,
    this.qty = 1,
    this.toppings = const [],
    this.note = '',
  });

  double get toppingPrice => toppings.fold(0.0, (s, t) => s + t.price);
  double get unitPrice => product.price + toppingPrice;
  double get subtotal => unitPrice * qty;
  double get totalCost => product.cost * qty;
}

class SaleItem {
  final String name;
  final int qty;
  final double price;
  final double cost;
  final List<String> toppings;
  final String note;

  SaleItem({
    required this.name,
    required this.qty,
    required this.price,
    required this.cost,
    this.toppings = const [],
    this.note = '',
  });

  Map<String, dynamic> toJson() => {
        'name': name,
        'qty': qty,
        'price': price,
        'cost': cost,
        'toppings': toppings,
        'note': note,
      };

  factory SaleItem.fromJson(Map<String, dynamic> json) => SaleItem(
        name: json['name'] as String,
        qty: (json['qty'] as num).toInt(),
        price: (json['price'] as num).toDouble(),
        cost: (json['cost'] as num).toDouble(),
        toppings: ((json['toppings'] as List<dynamic>?) ?? []).map((e) => e.toString()).toList(),
        note: (json['note'] as String?) ?? '',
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
  // Phase 1 fields (backward-compatible)
  final String orderType; // 'dine_in' | 'takeaway' | 'delivery'
  final String tableNo;
  final double serviceCharge;
  final double vatAmount;
  final String memberName;
  final String memberPhone;
  final int pointsEarned;
  bool isVoided;
  String voidReason;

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
    this.orderType = 'takeaway',
    this.tableNo = '',
    this.serviceCharge = 0,
    this.vatAmount = 0,
    this.memberName = '',
    this.memberPhone = '',
    this.pointsEarned = 0,
    this.isVoided = false,
    this.voidReason = '',
  });

  String get orderTypeLabel {
    switch (orderType) {
      case 'dine_in':
        return tableNo.isNotEmpty ? 'ทานที่ร้าน (โต๊ะ $tableNo)' : 'ทานที่ร้าน';
      case 'delivery':
        return 'เดลิเวอรี่';
      default:
        return 'ซื้อกลับบ้าน';
    }
  }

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
        'orderType': orderType,
        'tableNo': tableNo,
        'serviceCharge': serviceCharge,
        'vatAmount': vatAmount,
        'memberName': memberName,
        'memberPhone': memberPhone,
        'pointsEarned': pointsEarned,
        'isVoided': isVoided,
        'voidReason': voidReason,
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
        orderType: (json['orderType'] as String?) ?? 'takeaway',
        tableNo: (json['tableNo'] as String?) ?? '',
        serviceCharge: (json['serviceCharge'] as num?)?.toDouble() ?? 0,
        vatAmount: (json['vatAmount'] as num?)?.toDouble() ?? 0,
        memberName: (json['memberName'] as String?) ?? '',
        memberPhone: (json['memberPhone'] as String?) ?? '',
        pointsEarned: (json['pointsEarned'] as num?)?.toInt() ?? 0,
        isVoided: (json['isVoided'] as bool?) ?? false,
        voidReason: (json['voidReason'] as String?) ?? '',
      );
}

class ExpenseRecord {
  final String id;
  final String title;
  final String category;
  final double amount;
  final DateTime createdAt;

  ExpenseRecord({
    required this.id,
    required this.title,
    required this.category,
    required this.amount,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'category': category,
        'amount': amount,
        'createdAt': createdAt.toIso8601String(),
      };

  factory ExpenseRecord.fromJson(Map<String, dynamic> json) => ExpenseRecord(
        id: json['id'] as String,
        title: json['title'] as String,
        category: (json['category'] as String?) ?? 'ทั่วไป',
        amount: (json['amount'] as num).toDouble(),
        createdAt: DateTime.parse(json['createdAt'] as String),
      );
}

class MemberCustomer {
  final String id;
  String name;
  String phone;
  int points;

  MemberCustomer({
    required this.id,
    required this.name,
    required this.phone,
    this.points = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'points': points,
      };

  factory MemberCustomer.fromJson(Map<String, dynamic> json) => MemberCustomer(
        id: json['id'] as String,
        name: json['name'] as String,
        phone: json['phone'] as String,
        points: (json['points'] as num?)?.toInt() ?? 0,
      );
}

class ShopSettings {
  bool serviceChargeEnabled;
  double serviceChargePercent;
  bool vatEnabled;
  double vatPercent;
  bool vatIncluded;
  int bahtPerPoint;
  bool roleLockEnabled;
  String adminPin;
  bool isCashierMode;

  ShopSettings({
    this.serviceChargeEnabled = false,
    this.serviceChargePercent = 10.0,
    this.vatEnabled = false,
    this.vatPercent = 7.0,
    this.vatIncluded = true,
    this.bahtPerPoint = 20,
    this.roleLockEnabled = false,
    this.adminPin = '1234',
    this.isCashierMode = false,
  });

  Map<String, dynamic> toJson() => {
        'serviceChargeEnabled': serviceChargeEnabled,
        'serviceChargePercent': serviceChargePercent,
        'vatEnabled': vatEnabled,
        'vatPercent': vatPercent,
        'vatIncluded': vatIncluded,
        'bahtPerPoint': bahtPerPoint,
        'roleLockEnabled': roleLockEnabled,
        'adminPin': adminPin,
        'isCashierMode': isCashierMode,
      };

  factory ShopSettings.fromJson(Map<String, dynamic> json) => ShopSettings(
        serviceChargeEnabled: (json['serviceChargeEnabled'] as bool?) ?? false,
        serviceChargePercent: (json['serviceChargePercent'] as num?)?.toDouble() ?? 10.0,
        vatEnabled: (json['vatEnabled'] as bool?) ?? false,
        vatPercent: (json['vatPercent'] as num?)?.toDouble() ?? 7.0,
        vatIncluded: (json['vatIncluded'] as bool?) ?? true,
        bahtPerPoint: (json['bahtPerPoint'] as num?)?.toInt() ?? 20,
        roleLockEnabled: (json['roleLockEnabled'] as bool?) ?? false,
        adminPin: (json['adminPin'] as String?) ?? '1234',
        isCashierMode: (json['isCashierMode'] as bool?) ?? false,
      );
}

class PrinterSettings {
  String connectionType; // 'system' | 'network'
  String bluetoothMac;
  String bluetoothName;
  String printerIp;
  int printerPort;
  int paperWidth; // 58 | 80
  String storeName;
  String storeAddress;
  String storePhone;
  String taxId;
  String footerText;
  int copies;
  double fontSize;
  bool showStoreInfo;
  bool showOrderId;
  bool showDateTime;
  bool showToppings;
  bool showItemNote;
  bool showPaymentDetail;
  bool showCashChange;
  bool showFooter;
  bool autoCut;
  bool openDrawer;
  // Bluetooth multi-mode & buffer stability settings (v3.9)
  String btPrintMode; // 'raster_gs_v0' | 'raster_esc_star' | 'text_tis620' | 'text_ascii'
  int btBandHeight; // 8 | 12 | 16 | 24
  int btChunkSize; // 64 | 128 | 256 | 512
  int btChunkDelayMs; // 10 | 25 | 45 | 80
  int btBandDelayMs; // 20 | 45 | 80 | 120
  int btDarkness; // 135 | 165 | 195
  int btRetryCount; // 0..3
  int btFeedLines; // 2..6
  // Thai text & multi-protocol tuning (v3.10)
  int btCodePage; // -1 = auto/skip, 21, 26, 255
  int btCharsPerLine; // 0 = auto (32/48), or 24, 30, 32, 42, 48
  bool btUseCrLf; // true = \r\n, false = \n
  bool btBoldHeaderTotal; // ESC E / GS ! for store name & total in text modes
  // Bitmap/Raster, print speed & Thai font customization (v3.11)
  int btPrintSpeed; // 1 (slowest/safest) .. 5 (fastest)
  String btFontStyle; // 'sans' | 'bold' | 'serif' | 'mono'
  double btHeaderSizeDelta; // 0..14
  double btLineHeight; // 1.0..1.8
  double btPaddingX; // 0..24
  int btCustomWidthPx; // 0 = auto (384/576), or 320, 360, 384, 408, 512, 576
  bool btCancelChineseMode; // send FS . (0x1C 0x2E) after ESC @ to fix Chinese/GBK printers swallowing Thai/raster
  String receiptLanguage; // 'en' (100% English ASCII standard) | 'bilingual' (EN headers + TH details)

  PrinterSettings({
    this.connectionType = 'system',
    this.bluetoothMac = '',
    this.bluetoothName = '',
    this.printerIp = '192.168.1.100',
    this.printerPort = 9100,
    this.paperWidth = 58,
    this.storeName = 'ThaiPOS Cafe',
    this.storeAddress = '',
    this.storePhone = '',
    this.taxId = '',
    this.footerText = 'Thank you for your visit!',
    this.copies = 1,
    this.fontSize = 11,
    this.showStoreInfo = true,
    this.showOrderId = true,
    this.showDateTime = true,
    this.showToppings = true,
    this.showItemNote = true,
    this.showPaymentDetail = true,
    this.showCashChange = true,
    this.showFooter = true,
    this.autoCut = true,
    this.openDrawer = false,
    this.btPrintMode = 'text_ascii',
    this.btBandHeight = 8,
    this.btChunkSize = 128,
    this.btChunkDelayMs = 25,
    this.btBandDelayMs = 45,
    this.btDarkness = 165,
    this.btRetryCount = 2,
    this.btFeedLines = 4,
    this.btCodePage = 21,
    this.btCharsPerLine = 0,
    this.btUseCrLf = true,
    this.btBoldHeaderTotal = true,
    this.btPrintSpeed = 3,
    this.btFontStyle = 'sans',
    this.btHeaderSizeDelta = 6.0,
    this.btLineHeight = 1.25,
    this.btPaddingX = 10.0,
    this.btCustomWidthPx = 0,
    this.btCancelChineseMode = false,
    this.receiptLanguage = 'en',
  });

  Map<String, dynamic> toJson() => {
        'connectionType': connectionType,
        'bluetoothMac': bluetoothMac,
        'bluetoothName': bluetoothName,
        'printerIp': printerIp,
        'printerPort': printerPort,
        'paperWidth': paperWidth,
        'storeName': storeName,
        'storeAddress': storeAddress,
        'storePhone': storePhone,
        'taxId': taxId,
        'footerText': footerText,
        'copies': copies,
        'fontSize': fontSize,
        'showStoreInfo': showStoreInfo,
        'showOrderId': showOrderId,
        'showDateTime': showDateTime,
        'showToppings': showToppings,
        'showItemNote': showItemNote,
        'showPaymentDetail': showPaymentDetail,
        'showCashChange': showCashChange,
        'showFooter': showFooter,
        'autoCut': autoCut,
        'openDrawer': openDrawer,
        'btPrintMode': btPrintMode,
        'btBandHeight': btBandHeight,
        'btChunkSize': btChunkSize,
        'btChunkDelayMs': btChunkDelayMs,
        'btBandDelayMs': btBandDelayMs,
        'btDarkness': btDarkness,
        'btRetryCount': btRetryCount,
        'btFeedLines': btFeedLines,
        'btCodePage': btCodePage,
        'btCharsPerLine': btCharsPerLine,
        'btUseCrLf': btUseCrLf,
        'btBoldHeaderTotal': btBoldHeaderTotal,
        'btPrintSpeed': btPrintSpeed,
        'btFontStyle': btFontStyle,
        'btHeaderSizeDelta': btHeaderSizeDelta,
        'btLineHeight': btLineHeight,
        'btPaddingX': btPaddingX,
        'btCustomWidthPx': btCustomWidthPx,
        'btCancelChineseMode': btCancelChineseMode,
        'receiptLanguage': receiptLanguage,
      };

  factory PrinterSettings.fromJson(Map<String, dynamic> json) => PrinterSettings(
        connectionType: (json['connectionType'] as String?) ?? 'system',
        bluetoothMac: (json['bluetoothMac'] as String?) ?? '',
        bluetoothName: (json['bluetoothName'] as String?) ?? '',
        printerIp: (json['printerIp'] as String?) ?? '192.168.1.100',
        printerPort: (json['printerPort'] as num?)?.toInt() ?? 9100,
        paperWidth: (json['paperWidth'] as num?)?.toInt() ?? 58,
        storeName: (json['storeName'] as String?) ?? 'ThaiPOS Cafe',
        storeAddress: (json['storeAddress'] as String?) ?? '',
        storePhone: (json['storePhone'] as String?) ?? '',
        taxId: (json['taxId'] as String?) ?? '',
        footerText: (json['footerText'] as String?) ?? 'Thank you for your visit!',
        copies: (json['copies'] as num?)?.toInt() ?? 1,
        fontSize: (json['fontSize'] as num?)?.toDouble() ?? 11,
        showStoreInfo: (json['showStoreInfo'] as bool?) ?? true,
        showOrderId: (json['showOrderId'] as bool?) ?? true,
        showDateTime: (json['showDateTime'] as bool?) ?? true,
        showToppings: (json['showToppings'] as bool?) ?? true,
        showItemNote: (json['showItemNote'] as bool?) ?? true,
        showPaymentDetail: (json['showPaymentDetail'] as bool?) ?? true,
        showCashChange: (json['showCashChange'] as bool?) ?? true,
        showFooter: (json['showFooter'] as bool?) ?? true,
        autoCut: (json['autoCut'] as bool?) ?? true,
        openDrawer: (json['openDrawer'] as bool?) ?? false,
        btPrintMode: (json['btPrintMode'] as String?) ?? 'text_ascii',
        btBandHeight: (json['btBandHeight'] as num?)?.toInt() ?? 8,
        btChunkSize: (json['btChunkSize'] as num?)?.toInt() ?? 128,
        btChunkDelayMs: (json['btChunkDelayMs'] as num?)?.toInt() ?? 25,
        btBandDelayMs: (json['btBandDelayMs'] as num?)?.toInt() ?? 45,
        btDarkness: (json['btDarkness'] as num?)?.toInt() ?? 165,
        btRetryCount: (json['btRetryCount'] as num?)?.toInt() ?? 2,
        btFeedLines: (json['btFeedLines'] as num?)?.toInt() ?? 4,
        btCodePage: (json['btCodePage'] as num?)?.toInt() ?? 21,
        btCharsPerLine: (json['btCharsPerLine'] as num?)?.toInt() ?? 0,
        btUseCrLf: (json['btUseCrLf'] as bool?) ?? true,
        btBoldHeaderTotal: (json['btBoldHeaderTotal'] as bool?) ?? true,
        btPrintSpeed: (json['btPrintSpeed'] as num?)?.toInt() ?? 3,
        btFontStyle: (json['btFontStyle'] as String?) ?? 'sans',
        btHeaderSizeDelta: (json['btHeaderSizeDelta'] as num?)?.toDouble() ?? 6.0,
        btLineHeight: (json['btLineHeight'] as num?)?.toDouble() ?? 1.25,
        btPaddingX: (json['btPaddingX'] as num?)?.toDouble() ?? 10.0,
        btCustomWidthPx: (json['btCustomWidthPx'] as num?)?.toInt() ?? 0,
        btCancelChineseMode: (json['btCancelChineseMode'] as bool?) ?? false,
        receiptLanguage: (json['receiptLanguage'] as String?) ?? 'en',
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

Widget buildProductImage(Product p, {double size = 48, double radius = 12}) {
  if (p.imageBase64.isNotEmpty) {
    try {
      final bytes = base64Decode(p.imageBase64);
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: Image.memory(
          bytes,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => _emojiBox(p.emoji, size, radius),
        ),
      );
    } catch (_) {
      return _emojiBox(p.emoji, size, radius);
    }
  }
  return _emojiBox(p.emoji, size, radius);
}

Widget _emojiBox(String emoji, double size, double radius) {
  return Container(
    width: size,
    height: size,
    decoration: BoxDecoration(
      color: const Color(0xFFF1F5F9),
      borderRadius: BorderRadius.circular(radius),
    ),
    alignment: Alignment.center,
    child: Text(emoji, style: TextStyle(fontSize: size * 0.52)),
  );
}

class PosHomePage extends StatefulWidget {
  const PosHomePage({super.key});

  @override
  State<PosHomePage> createState() => _PosHomePageState();
}

class _PosHomePageState extends State<PosHomePage> {
  static const String _productsKey = 'pos_products_v1';
  static const String _ordersKey = 'pos_orders_v1';
  static const String _toppingsKey = 'pos_toppings_v1';
  static const String _printerKey = 'pos_printer_v1';
  static const String _expensesKey = 'pos_expenses_v1';
  static const String _membersKey = 'pos_members_v1';
  static const String _shopKey = 'pos_shop_v1';

  final ImagePicker _picker = ImagePicker();
  final FlutterLocalNotificationsPlugin _localNotif = FlutterLocalNotificationsPlugin();
  String _reportRange = 'all'; // 'today' | '7d' | 'month' | 'all'
  bool _dailyClosingEnabled = false;
  int _dailyClosingHour = 21;

  int _selectedTab = 0;
  String _selectedCategory = 'ทั้งหมด';
  String _searchQuery = '';
  double _discount = 0;
  String _appVersion = '-';
  bool _checkingUpdate = false;
  bool _printing = false;
  bool _btBusy = false;
  bool _btConnected = false;
  List<BluetoothInfo> _btDevices = [];
  bool _bleBusy = false;
  bool _bleConnected = false;
  int _bleMtu = 23;
  String _bleWriteUuid = '';
  fbp.BluetoothDevice? _bleDevice;
  fbp.BluetoothCharacteristic? _bleWriteChar;
  List<fbp.ScanResult> _bleDevices = [];

  List<Product> _products = [];
  List<ToppingOption> _toppings = [];
  List<CartItem> _cart = [];
  List<SaleOrder> _orders = [];
  PrinterSettings _printer = PrinterSettings();
  ShopSettings _shop = ShopSettings();
  List<ExpenseRecord> _expenses = [];
  List<MemberCustomer> _members = [];
  String _orderType = 'takeaway'; // 'dine_in' | 'takeaway' | 'delivery'
  String _tableNo = '';
  MemberCustomer? _selectedMember;
  bool _loading = true;
  bool _keepScreenOn = true;
  bool _autoDimEnabled = true;
  int _autoDimSeconds = 60;
  double _autoDimLevel = 0.65;
  bool _isDimmed = false;
  bool _fcmReady = false;
  Timer? _idleDimTimer;

  @override
  void initState() {
    super.initState();
    _initNotifications();
    _initFcmPush();
    _loadScreenPowerPrefs();
    _loadData();
    _initVersionAndCheckUpdate();
  }

  @override
  void dispose() {
    _idleDimTimer?.cancel();
    super.dispose();
  }

  Future<void> _initFcmPush() async {
    try {
      final messaging = FirebaseMessaging.instance;
      await messaging.requestPermission(alert: true, badge: true, sound: true);
      await messaging.subscribeToTopic('app_updates');
      FirebaseMessaging.onMessage.listen((RemoteMessage msg) {
        final title = msg.notification?.title ?? (msg.data['title']?.toString() ?? 'ThaiPOS มีอัปเดตใหม่');
        final body = msg.notification?.body ?? (msg.data['body']?.toString() ?? 'แตะเพื่อตรวจสอบและดาวน์โหลดอัปเดต');
        _showLocalNotification(title, body, id: 2002);
        if (msg.data['type'] == 'app_update' && mounted) {
          _checkForUpdate(silent: false);
        }
      });
      FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage msg) {
        if (mounted) _checkForUpdate(silent: false);
      });
      final initialMsg = await messaging.getInitialMessage();
      if (initialMsg != null && mounted) {
        Future<void>.delayed(const Duration(seconds: 1), () {
          if (mounted) _checkForUpdate(silent: false);
        });
      }
      if (mounted) setState(() => _fcmReady = true);
    } catch (_) {
      // Safe fallback when google-services.json isn't configured yet
    }
  }

  Future<void> _loadScreenPowerPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keepOn = prefs.getBool('screen_keep_on') ?? true;
      final autoDim = prefs.getBool('screen_auto_dim') ?? true;
      final dimSec = prefs.getInt('screen_auto_dim_sec') ?? 60;
      final dimLvl = prefs.getDouble('screen_auto_dim_level') ?? 0.65;
      if (mounted) {
        setState(() {
          _keepScreenOn = keepOn;
          _autoDimEnabled = autoDim;
          _autoDimSeconds = dimSec;
          _autoDimLevel = dimLvl.clamp(0.30, 0.85);
        });
      }
      await WakelockPlus.toggle(enable: keepOn);
      _resetIdleDimTimer();
    } catch (_) {}
  }

  Future<void> _saveScreenPowerPrefs() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('screen_keep_on', _keepScreenOn);
      await prefs.setBool('screen_auto_dim', _autoDimEnabled);
      await prefs.setInt('screen_auto_dim_sec', _autoDimSeconds);
      await prefs.setDouble('screen_auto_dim_level', _autoDimLevel);
      await WakelockPlus.toggle(enable: _keepScreenOn);
    } catch (_) {}
    _resetIdleDimTimer();
  }

  void _resetIdleDimTimer() {
    _idleDimTimer?.cancel();
    if (_isDimmed && mounted) {
      setState(() => _isDimmed = false);
    }
    if (!_autoDimEnabled) return;
    _idleDimTimer = Timer(Duration(seconds: _autoDimSeconds.clamp(10, 600)), () {
      if (mounted && _autoDimEnabled) {
        setState(() => _isDimmed = true);
      }
    });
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

  List<ToppingOption> _defaultToppings() => [
        ToppingOption(id: 't1', name: 'ไข่มุก', price: 10),
        ToppingOption(id: 't2', name: 'วิปครีม', price: 15),
        ToppingOption(id: 't3', name: 'ช็อตกาแฟเพิ่ม', price: 15),
        ToppingOption(id: 't4', name: 'เจลลี่บราวน์ชูการ์', price: 10),
        ToppingOption(id: 't5', name: 'เปลี่ยนเป็นนมโอ๊ต', price: 20),
      ];

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    final prodRaw = prefs.getString(_productsKey);
    final orderRaw = prefs.getString(_ordersKey);
    final toppingRaw = prefs.getString(_toppingsKey);
    final printerRaw = prefs.getString(_printerKey);
    final expenseRaw = prefs.getString(_expensesKey);
    final memberRaw = prefs.getString(_membersKey);
    final shopRaw = prefs.getString(_shopKey);

    setState(() {
      if (prodRaw != null) {
        final decoded = jsonDecode(prodRaw) as List<dynamic>;
        _products = decoded.map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
      } else {
        _products = _defaultProducts();
      }

      if (toppingRaw != null) {
        final decoded = jsonDecode(toppingRaw) as List<dynamic>;
        _toppings = decoded.map((e) => ToppingOption.fromJson(e as Map<String, dynamic>)).toList();
      } else {
        _toppings = _defaultToppings();
      }

      if (orderRaw != null) {
        final decoded = jsonDecode(orderRaw) as List<dynamic>;
        _orders = decoded.map((e) => SaleOrder.fromJson(e as Map<String, dynamic>)).toList();
      }

      if (printerRaw != null) {
        _printer = PrinterSettings.fromJson(jsonDecode(printerRaw) as Map<String, dynamic>);
      }
      if (expenseRaw != null) {
        final decoded = jsonDecode(expenseRaw) as List<dynamic>;
        _expenses = decoded.map((e) => ExpenseRecord.fromJson(e as Map<String, dynamic>)).toList();
      }
      if (memberRaw != null) {
        final decoded = jsonDecode(memberRaw) as List<dynamic>;
        _members = decoded.map((e) => MemberCustomer.fromJson(e as Map<String, dynamic>)).toList();
      }
      if (shopRaw != null) {
        _shop = ShopSettings.fromJson(jsonDecode(shopRaw) as Map<String, dynamic>);
      }
      _dailyClosingEnabled = prefs.getBool('daily_closing_enabled') ?? false;
      _dailyClosingHour = prefs.getInt('daily_closing_hour') ?? 21;
      _loading = false;
    });
  }

  Future<void> _saveProducts() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_productsKey, jsonEncode(_products.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveToppings() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_toppingsKey, jsonEncode(_toppings.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveOrders() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_ordersKey, jsonEncode(_orders.map((e) => e.toJson()).toList()));
  }

  Future<void> _savePrinter() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_printerKey, jsonEncode(_printer.toJson()));
  }

  Future<void> _saveExpenses() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_expensesKey, jsonEncode(_expenses.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveMembers() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_membersKey, jsonEncode(_members.map((e) => e.toJson()).toList()));
  }

  Future<void> _saveShop() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_shopKey, jsonEncode(_shop.toJson()));
  }

  bool get _isLockedCashier => _shop.roleLockEnabled && _shop.isCashierMode;

  Future<void> _initNotifications() async {
    try {
      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      await _localNotif.initialize(const InitializationSettings(android: androidInit));
      await Permission.notification.request();
    } catch (_) {}
  }

  Future<void> _showLocalNotification(String title, String body, {int id = 1}) async {
    try {
      const androidDetails = AndroidNotificationDetails(
        'thaipos_alerts',
        'ThaiPOS แจ้งเตือน',
        channelDescription: 'แจ้งเตือนอัปเดตเวอร์ชันใหม่และสินค้าใกล้หมด',
        importance: Importance.high,
        priority: Priority.high,
        playSound: true,
      );
      await _localNotif.show(id, title, body, const NotificationDetails(android: androidDetails));
    } catch (_) {}
  }

  String _buildBackupJson() {
    final map = {
      'app': 'ThaiPOS',
      'version': _appVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      'products': _products.map((e) => e.toJson()).toList(),
      'toppings': _toppings.map((e) => e.toJson()).toList(),
      'orders': _orders.map((e) => e.toJson()).toList(),
      'expenses': _expenses.map((e) => e.toJson()).toList(),
      'members': _members.map((e) => e.toJson()).toList(),
      'shop': _shop.toJson(),
      'printer': _printer.toJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(map);
  }

  Future<void> _exportBackupJson() async {
    try {
      final jsonStr = _buildBackupJson();
      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now();
      final fname = 'ThaiPOS-backup-${ts.year}${ts.month.toString().padLeft(2, '0')}${ts.day.toString().padLeft(2, '0')}.json';
      final file = File('${dir.path}/$fname');
      await file.writeAsString(jsonStr, encoding: utf8);
      await Clipboard.setData(ClipboardData(text: jsonStr));
      _toast('สำรองข้อมูลแล้ว: $fname (คัดลอก JSON ลงคลิปบอร์ดให้ด้วย)');
      await OpenFilex.open(file.path);
    } catch (e) {
      _toast('สำรองข้อมูลไม่สำเร็จ: $e');
    }
  }

  Future<void> _showRestoreBackupDialog() async {
    final ctrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('กู้คืนข้อมูลจาก JSON'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('วางข้อความ JSON ที่สำรองไว้ (จะทับข้อมูลปัจจุบัน)', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 8),
            TextField(
              controller: ctrl,
              maxLines: 6,
              decoration: const InputDecoration(border: OutlineInputBorder(), hintText: '{"app": "ThaiPOS", ...}'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
          FilledButton(
            onPressed: () async {
              try {
                final decoded = jsonDecode(ctrl.text.trim()) as Map<String, dynamic>;
                setState(() {
                  if (decoded['products'] is List) {
                    _products = (decoded['products'] as List).map((e) => Product.fromJson(e as Map<String, dynamic>)).toList();
                  }
                  if (decoded['toppings'] is List) {
                    _toppings = (decoded['toppings'] as List).map((e) => ToppingOption.fromJson(e as Map<String, dynamic>)).toList();
                  }
                  if (decoded['orders'] is List) {
                    _orders = (decoded['orders'] as List).map((e) => SaleOrder.fromJson(e as Map<String, dynamic>)).toList();
                  }
                  if (decoded['expenses'] is List) {
                    _expenses = (decoded['expenses'] as List).map((e) => ExpenseRecord.fromJson(e as Map<String, dynamic>)).toList();
                  }
                  if (decoded['members'] is List) {
                    _members = (decoded['members'] as List).map((e) => MemberCustomer.fromJson(e as Map<String, dynamic>)).toList();
                  }
                  if (decoded['shop'] is Map<String, dynamic>) {
                    _shop = ShopSettings.fromJson(decoded['shop'] as Map<String, dynamic>);
                  }
                  if (decoded['printer'] is Map<String, dynamic>) {
                    _printer = PrinterSettings.fromJson(decoded['printer'] as Map<String, dynamic>);
                  }
                });
                await _saveProducts();
                await _saveToppings();
                await _saveOrders();
                await _saveExpenses();
                await _saveMembers();
                await _saveShop();
                await _savePrinter();
                if (ctx.mounted) Navigator.pop(ctx);
                _toast('กู้คืนข้อมูลสำเร็จแล้ว!');
              } catch (e) {
                _toast('รูปแบบ JSON ไม่ถูกต้อง: $e');
              }
            },
            child: const Text('กู้คืน'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportSalesCsv() async {
    try {
      String esc(String s) {
        final q = s.replaceAll('"', '""');
        return '"$q"';
      }
      final sb = StringBuffer();
      // UTF-8 BOM so Microsoft Excel displays Thai properly
      sb.write('\uFEFF');
      sb.writeln('OrderID,DateTime,Type,Table,Subtotal,Discount,ServiceCharge,VAT,Total,Cost,Profit,Payment,Member,Points');
      for (final o in _orders) {
        final profit = o.total - o.totalCost;
        sb.writeln([
          esc(o.id),
          esc(formatDateTime(o.createdAt)),
          esc(o.orderTypeLabel),
          esc(o.tableNo),
          o.subtotal.toStringAsFixed(2),
          o.discount.toStringAsFixed(2),
          o.serviceCharge.toStringAsFixed(2),
          o.vatAmount.toStringAsFixed(2),
          o.total.toStringAsFixed(2),
          o.totalCost.toStringAsFixed(2),
          profit.toStringAsFixed(2),
          esc(o.paymentMethod),
          esc(o.memberName),
          o.pointsEarned,
        ].join(','));
      }
      final dir = await getApplicationDocumentsDirectory();
      final ts = DateTime.now();
      final fname = 'ThaiPOS-sales-${ts.year}${ts.month.toString().padLeft(2, '0')}${ts.day.toString().padLeft(2, '0')}.csv';
      final file = File('${dir.path}/$fname');
      await file.writeAsString(sb.toString(), encoding: utf8);
      _toast('ส่งออกรายงาน CSV แล้ว: $fname');
      await OpenFilex.open(file.path);
    } catch (e) {
      _toast('ส่งออก CSV ไม่สำเร็จ: $e');
    }
  }

  Future<void> _showChangeAdminPinDialog() async {
    final pinCtrl = TextEditingController(text: _shop.adminPin);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('เปลี่ยนรหัส PIN เจ้าของร้าน'),
        content: TextField(
          controller: pinCtrl,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(labelText: 'PIN ใหม่ (4–6 หลัก)', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
          FilledButton(
            onPressed: () async {
              final p = pinCtrl.text.trim();
              if (p.length < 4) {
                _toast('กรุณาตั้ง PIN อย่างน้อย 4 หลัก');
                return;
              }
              setState(() => _shop.adminPin = p);
              await _saveShop();
              if (ctx.mounted) Navigator.pop(ctx);
              _toast('เปลี่ยนรหัส PIN เรียบร้อยแล้ว');
            },
            child: const Text('บันทึก'),
          ),
        ],
      ),
    );
  }

  bool _isInSelectedRange(DateTime dt) {
    final now = DateTime.now();
    switch (_reportRange) {
      case 'today':
        return dt.year == now.year && dt.month == now.month && dt.day == now.day;
      case '7d':
        return now.difference(dt).inDays <= 7;
      case 'month':
        return dt.year == now.year && dt.month == now.month;
      default:
        return true;
    }
  }

  Future<void> _cleanupOldUpdateFiles() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final entries = tempDir.listSync();
      for (final entity in entries) {
        if (entity is File && entity.path.toLowerCase().endsWith('.apk')) {
          await entity.delete();
        }
      }
    } catch (_) {}
  }

  Future<void> _initVersionAndCheckUpdate() async {
    await _cleanupOldUpdateFiles();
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
      final res = await http
          .get(uri, headers: {'Accept': 'application/vnd.github+json'})
          .timeout(const Duration(seconds: 10));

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
          final prefs = await SharedPreferences.getInstance();
          final notifiedKey = 'update_notified_tag_$tagName';
          final alreadyNotified = prefs.getBool(notifiedKey) ?? false;

          // แจ้งเตือนอัตโนมัติเฉพาะการเปิดแอปครั้งแรกของเวอร์ชันนั้นเท่านั้น
          if (silent && alreadyNotified) {
            return;
          }
          await prefs.setBool(notifiedKey, true);

          if (mounted) {
            await _showInAppUpdateDialog(
              currentVersion: info.version,
              latestVersion: releaseName,
              notes: body,
              downloadUrl: downloadUrl,
            );
          }
        } else {
          await _cleanupOldUpdateFiles();
          if (!silent) _toast('แอปเป็นเวอร์ชันล่าสุดแล้ว (v${info.version})');
        }
      } else if (!silent) {
        _toast('ยังไม่พบ Release ใหม่บน GitHub');
      }
    } catch (_) {
      if (!silent && mounted) {
        _toast('ไม่สามารถตรวจสอบอัปเดตได้ กรุณาตรวจสอบอินเทอร์เน็ต');
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _showInAppUpdateDialog({
    required String currentVersion,
    required String latestVersion,
    required String notes,
    required String downloadUrl,
  }) async {
    bool isDownloading = false;
    double progress = 0.0;
    String statusText = '';
    String? errorText;
    String? downloadedApkPath;

    await showDialog<void>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> startDownloadAndInstall() async {
            setDialogState(() {
              isDownloading = true;
              progress = 0.0;
              errorText = null;
              statusText = 'กำลังเชื่อมต่อเซิร์ฟเวอร์ดาวน์โหลด...';
            });

            http.Client? client;
            IOSink? sink;
            try {
              final tempDir = await getTemporaryDirectory();
              final apkPath = '${tempDir.path}/pos-mobile-update.apk';
              final file = File(apkPath);
              if (await file.exists()) {
                await file.delete();
              }

              client = http.Client();
              final request = http.Request('GET', Uri.parse(downloadUrl));
              final response = await client.send(request);

              if (response.statusCode != 200) {
                throw Exception('ดาวน์โหลดไม่สำเร็จ (HTTP ${response.statusCode})');
              }

              final totalBytes = response.contentLength ?? 0;
              int receivedBytes = 0;
              sink = file.openWrite();

              await for (final chunk in response.stream) {
                sink.add(chunk);
                receivedBytes += chunk.length;
                final pct = totalBytes > 0 ? (receivedBytes / totalBytes).clamp(0.0, 1.0) : 0.0;
                final mbDone = (receivedBytes / (1024 * 1024)).toStringAsFixed(1);
                final mbTotal = totalBytes > 0 ? ' / ${(totalBytes / (1024 * 1024)).toStringAsFixed(1)} MB' : ' MB';
                setDialogState(() {
                  progress = pct;
                  statusText = totalBytes > 0
                      ? 'กำลังดาวน์โหลด ${(pct * 100).toStringAsFixed(0)}% ($mbDone$mbTotal)'
                      : 'กำลังดาวน์โหลด $mbDone MB';
                });
              }

              await sink.flush();
              await sink.close();
              sink = null;
              client.close();
              client = null;

              downloadedApkPath = apkPath;
              setDialogState(() {
                progress = 1.0;
                statusText = 'ดาวน์โหลดครบ 100% กำลังเปิดหน้าติดตั้ง...';
              });

              final result = await OpenFilex.open(
                apkPath,
                type: 'application/vnd.android.package-archive',
              );

              if (result.type != ResultType.done) {
                setDialogState(() {
                  isDownloading = false;
                  statusText = 'ดาวน์โหลดเสร็จแล้ว แต่เปิดติดตั้งไม่สำเร็จ: ${result.message}';
                });
              } else {
                setDialogState(() {
                  isDownloading = false;
                  statusText = 'เปิดหน้าติดตั้งแล้ว กด "อัปเดต" เพื่อติดตั้งและเปิดแอปใหม่';
                });
              }
            } catch (e) {
              setDialogState(() {
                isDownloading = false;
                errorText = 'เกิดข้อผิดพลาด: $e';
                statusText = '';
              });
            } finally {
              await sink?.close();
              client?.close();
            }
          }

          return PopScope(
            canPop: !isDownloading,
            child: AlertDialog(
              title: const Row(
                children: [
                  Icon(Icons.system_update, color: Color(0xFF2563EB)),
                  SizedBox(width: 8),
                  Expanded(child: Text('มีเวอร์ชันใหม่พร้อมอัปเดต', style: TextStyle(fontSize: 18))),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('เวอร์ชันปัจจุบัน: v$currentVersion', style: const TextStyle(fontSize: 13)),
                          Text(
                            'เวอร์ชันใหม่: $latestVersion',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF2563EB),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Text('รายละเอียดการอัปเดต:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(height: 4),
                    Text(
                      notes.trim().isNotEmpty ? notes.trim() : 'ปรับปรุงประสิทธิภาพและแก้ไขบั๊ก',
                      style: const TextStyle(fontSize: 13, height: 1.35),
                    ),
                    if (isDownloading || progress > 0 || statusText.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: LinearProgressIndicator(
                          value: (isDownloading && progress == 0) ? null : progress,
                          minHeight: 10,
                          color: const Color(0xFF2563EB),
                          backgroundColor: const Color(0xFFE2E8F0),
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        statusText,
                        style: const TextStyle(fontSize: 12, color: Colors.black87),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (errorText != null) ...[
                      const SizedBox(height: 8),
                      Text(errorText!, style: const TextStyle(fontSize: 12, color: Colors.red)),
                    ],
                  ],
                ),
              ),
              actions: [
                if (!isDownloading)
                  TextButton(
                    onPressed: () => Navigator.pop(dialogCtx),
                    child: const Text('ปิด'),
                  ),
                if (downloadedApkPath != null && !isDownloading)
                  OutlinedButton.icon(
                    onPressed: () => OpenFilex.open(
                      downloadedApkPath!,
                      type: 'application/vnd.android.package-archive',
                    ),
                    icon: const Icon(Icons.install_mobile),
                    label: const Text('ติดตั้งอีกครั้ง'),
                  )
                else
                  FilledButton.icon(
                    style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                    onPressed: isDownloading ? null : startDownloadAndInstall,
                    icon: const Icon(Icons.download),
                    label: Text(isDownloading ? 'กำลังโหลด...' : 'อัปเดตผ่านแอป'),
                  ),
              ],
            ),
          );
        },
      ),
    );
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
  double get _cartAfterDiscount => (_cartSubtotal - _discount).clamp(0, double.infinity);
  double get _cartServiceCharge => _shop.serviceChargeEnabled
      ? _cartAfterDiscount * (_shop.serviceChargePercent / 100.0)
      : 0.0;
  double get _cartVat {
    if (!_shop.vatEnabled) return 0.0;
    final base = _cartAfterDiscount + _cartServiceCharge;
    return _shop.vatIncluded
        ? (base * _shop.vatPercent / (100.0 + _shop.vatPercent))
        : (base * (_shop.vatPercent / 100.0));
  }
  double get _cartTotal => _cartAfterDiscount + _cartServiceCharge + (_shop.vatEnabled && !_shop.vatIncluded ? _cartVat : 0.0);

  void _addCartLine({
    required Product product,
    required List<ToppingOption> toppings,
    required String note,
    required int qty,
  }) {
    final sortedIds = toppings.map((t) => t.id).toList()..sort();
    final key = '${product.id}|${sortedIds.join(',')}|${note.trim()}';
    setState(() {
      final idx = _cart.indexWhere((c) => c.lineId == key);
      if (idx >= 0) {
        _cart[idx].qty += qty;
      } else {
        _cart.add(CartItem(
          lineId: key,
          product: product,
          qty: qty,
          toppings: List<ToppingOption>.from(toppings),
          note: note.trim(),
        ));
      }
    });
  }

  void _updateCartQty(String lineId, int delta) {
    setState(() {
      final idx = _cart.indexWhere((c) => c.lineId == lineId);
      if (idx < 0) return;
      _cart[idx].qty += delta;
      if (_cart[idx].qty <= 0) _cart.removeAt(idx);
      if (_cart.isEmpty) _discount = 0;
    });
  }

  double _weightToGrams(double val, String unit) {
    if (unit == 'kg') return val * 1000.0;
    if (unit == 'ขีด') return val * 100.0;
    return val;
  }

  String _formatWeightLabel(double val, String unit) {
    final s = val == val.roundToDouble() ? val.toInt().toString() : val.toStringAsFixed(val < 1 ? 3 : 2).replaceAll(RegExp(r'0+$'), '').replaceAll(RegExp(r'\.$'), '');
    return '$s $unit';
  }

  void _showWeightDialog({Product? product}) {
    final isQuick = product == null;
    final nameCtrl = TextEditingController(text: product?.name ?? '');
    final priceCtrl = TextEditingController(
      text: product != null
          ? (product.price == product.price.roundToDouble() ? product.price.toInt().toString() : product.price.toStringAsFixed(2))
          : '',
    );
    String baseUnit = product?.weightUnit ?? 'kg';
    String inputUnit = baseUnit;
    final weightCtrl = TextEditingController();
    final tareCtrl = TextEditingController();
    final noteCtrl = TextEditingController();

    List<double> quickWeights(String u) {
      if (u == 'kg') return [0.25, 0.5, 1.0, 1.5, 2.0, 3.0];
      if (u == 'ขีด') return [1.0, 2.0, 3.0, 5.0, 10.0];
      return [100.0, 200.0, 250.0, 300.0, 500.0, 1000.0];
    }

    showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final double unitPrice = double.tryParse(priceCtrl.text.trim()) ?? 0.0;
          final double gross = double.tryParse(weightCtrl.text.trim()) ?? 0.0;
          final double tare = double.tryParse(tareCtrl.text.trim()) ?? 0.0;
          final double grossG = _weightToGrams(gross, inputUnit);
          final double tareG = _weightToGrams(tare, inputUnit);
          final double netG = (grossG - tareG).clamp(0.0, double.infinity);
          final double baseUnitG = _weightToGrams(1.0, baseUnit);
          final double netInBase = baseUnitG > 0 ? netG / baseUnitG : 0.0;
          final double netInInput = _weightToGrams(1.0, inputUnit) > 0 ? netG / _weightToGrams(1.0, inputUnit) : 0.0;
          final double totalPrice = (unitPrice * netInBase);
          final double roundedPrice = (totalPrice * 100).round() / 100.0;

          return AlertDialog(
            title: Row(
              children: [
                const Icon(Icons.scale_outlined, color: Color(0xFF2563EB)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    isQuick ? 'ชั่งขายด่วน' : product.name,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (isQuick) ...[
                    TextField(
                      controller: nameCtrl,
                      decoration: const InputDecoration(labelText: 'ชื่อสินค้า (เช่น หมูกรอบ, ทุเรียน)', isDense: true),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: priceCtrl,
                            keyboardType: const TextInputType.numberWithOptions(decimal: true),
                            onChanged: (_) => setDialogState(() {}),
                            decoration: InputDecoration(labelText: 'ราคา / $baseUnit (บาท)', isDense: true),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    const Text('หน่วยราคา:', style: TextStyle(fontSize: 12, color: Colors.black54)),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 6,
                      children: ['kg', 'ขีด', 'g'].map((u) {
                        return ChoiceChip(
                          visualDensity: VisualDensity.compact,
                          label: Text(u == 'kg' ? 'กก. (kg)' : (u == 'g' ? 'กรัม (g)' : 'ขีด (100g)')),
                          selected: baseUnit == u,
                          onSelected: (_) => setDialogState(() {
                            baseUnit = u;
                            inputUnit = u;
                          }),
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 8),
                  ] else ...[
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(
                        'ราคาตั้งต้น: ${formatBaht(product.price)} / $baseUnit',
                        style: const TextStyle(fontWeight: FontWeight.w600, color: Color(0xFF2563EB)),
                      ),
                    ),
                    const SizedBox(height: 10),
                  ],
                  const Text('หน่วยที่กรอกน้ำหนัก:', style: TextStyle(fontSize: 12, color: Colors.black54)),
                  const SizedBox(height: 4),
                  Wrap(
                    spacing: 6,
                    children: ['kg', 'ขีด', 'g'].map((u) {
                      return ChoiceChip(
                        visualDensity: VisualDensity.compact,
                        label: Text(u == 'kg' ? 'กก. (kg)' : (u == 'g' ? 'กรัม (g)' : 'ขีด (100g)')),
                        selected: inputUnit == u,
                        onSelected: (_) => setDialogState(() => inputUnit = u),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: weightCtrl,
                    autofocus: !isQuick,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: 'น้ำหนักที่ชั่งได้ ($inputUnit)',
                      border: const OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: quickWeights(inputUnit).map((w) {
                      final lbl = w == w.roundToDouble() ? w.toInt().toString() : w.toString();
                      return ActionChip(
                        visualDensity: VisualDensity.compact,
                        label: Text('$lbl $inputUnit', style: const TextStyle(fontSize: 12)),
                        onPressed: () => setDialogState(() => weightCtrl.text = lbl),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    controller: tareCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    onChanged: (_) => setDialogState(() {}),
                    decoration: InputDecoration(
                      labelText: 'หักน้ำหนักถุง/ภาชนะ ($inputUnit) — ไม่บังคับ',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    controller: noteCtrl,
                    decoration: const InputDecoration(labelText: 'หมายเหตุ (ไม่บังคับ)', isDense: true),
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFDBEAFE),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'น้ำหนักสุทธิ: ${_formatWeightLabel(netInInput, inputUnit)} (${netG.toStringAsFixed(0)} g)',
                          style: const TextStyle(fontSize: 12.5, color: Color(0xFF1E3A8A)),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'เป็นเงิน: ${formatBaht(roundedPrice)}',
                          style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF2563EB)),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('ยกเลิก')),
              FilledButton.icon(
                onPressed: () {
                  final itemName = isQuick
                      ? (nameCtrl.text.trim().isEmpty ? 'สินค้าชั่งขาย' : nameCtrl.text.trim())
                      : product.name;
                  if (unitPrice <= 0 || netG <= 0 || roundedPrice <= 0) {
                    _toast('กรุณากรอกราคาและน้ำหนักให้มากกว่า 0');
                    return;
                  }
                  final wLabel = _formatWeightLabel(netInInput, inputUnit);
                  final double lineCost = isQuick ? 0.0 : (product.cost * netInBase);
                  final weightedProduct = Product(
                    id: product?.id ?? 'w_${DateTime.now().millisecondsSinceEpoch}',
                    name: '$itemName ($wLabel)',
                    category: product?.category ?? 'ชั่งขาย',
                    price: roundedPrice,
                    cost: (lineCost * 100).round() / 100.0,
                    stock: product?.stock ?? 999,
                    emoji: product?.emoji ?? '⚖️',
                    imageBase64: product?.imageBase64 ?? '',
                    isByWeight: true,
                    weightUnit: baseUnit,
                  );
                  final noteText = tare > 0
                      ? 'ชั่ง $wLabel (หักภาชนะ ${_formatWeightLabel(tare, inputUnit)})${noteCtrl.text.trim().isNotEmpty ? ' • ${noteCtrl.text.trim()}' : ''}'
                      : noteCtrl.text.trim();
                  setState(() {
                    _cart.add(CartItem(
                      lineId: 'wline_${DateTime.now().microsecondsSinceEpoch}',
                      product: weightedProduct,
                      qty: 1,
                      note: noteText,
                    ));
                  });
                  Navigator.pop(dialogCtx);
                  _toast('เพิ่ม $itemName ($wLabel) = ${formatBaht(roundedPrice)}');
                },
                icon: const Icon(Icons.add_shopping_cart, size: 18),
                label: const Text('เพิ่มลงบิล'),
              ),
            ],
          );
        },
      ),
    );
  }

  // ===== Customize Product (Toppings + Note + Qty) =====
  void _showProductCustomizeSheet(Product product) {
    final selected = <String>{};
    final noteCtrl = TextEditingController();
    int qty = 1;
    final quickNotes = ['หวานน้อย', 'หวาน 0%', 'หวานปกติ', 'แยกน้ำแข็ง', 'ไม่ใส่น้ำแข็ง', 'ใส่ถุงแยก'];

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final chosenToppings = _toppings.where((t) => selected.contains(t.id)).toList();
            final unitPrice = product.price + chosenToppings.fold(0.0, (s, t) => s + t.price);
            final totalLine = unitPrice * qty;

            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 16,
                  right: 16,
                  top: 16,
                  bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          buildProductImage(product, size: 64, radius: 14),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(product.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                                Text(
                                  '${product.category} • ราคาเริ่มต้น ${formatBaht(product.price)}',
                                  style: const TextStyle(fontSize: 12, color: Colors.black54),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(sheetCtx),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                      const Divider(height: 20),
                      if (_toppings.isNotEmpty) ...[
                        const Text('เลือกท็อปปิ้ง (เพิ่มได้หลายอย่าง)', style: TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: _toppings.map((t) {
                            final isOn = selected.contains(t.id);
                            return FilterChip(
                              label: Text('${t.name} (+${formatBaht(t.price)})'),
                              selected: isOn,
                              onSelected: (v) {
                                setSheetState(() {
                                  if (v) {
                                    selected.add(t.id);
                                  } else {
                                    selected.remove(t.id);
                                  }
                                });
                              },
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 14),
                      ],
                      const Text('หมายเหตุเมนู', style: TextStyle(fontWeight: FontWeight.bold)),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: quickNotes.map((n) {
                          return ActionChip(
                            label: Text(n, style: const TextStyle(fontSize: 12)),
                            onPressed: () {
                              final current = noteCtrl.text.trim();
                              if (current.isEmpty) {
                                noteCtrl.text = n;
                              } else if (!current.contains(n)) {
                                noteCtrl.text = '$current, $n';
                              }
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: noteCtrl,
                        decoration: const InputDecoration(
                          hintText: 'เช่น หวานน้อย, ไม่ใส่ผัก, แยกน้ำซุป...',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Row(
                        children: [
                          Container(
                            decoration: BoxDecoration(
                              border: Border.all(color: const Color(0xFFCBD5E1)),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Row(
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.remove),
                                  onPressed: qty > 1 ? () => setSheetState(() => qty--) : null,
                                ),
                                Text('$qty', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                                IconButton(
                                  icon: const Icon(Icons.add),
                                  onPressed: () => setSheetState(() => qty++),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                padding: const EdgeInsets.symmetric(vertical: 14),
                              ),
                              onPressed: () {
                                _addCartLine(
                                  product: product,
                                  toppings: chosenToppings,
                                  note: noteCtrl.text,
                                  qty: qty,
                                );
                                Navigator.pop(sheetCtx);
                              },
                              icon: const Icon(Icons.add_shopping_cart),
                              label: Text('เพิ่มลงตะกร้า ${formatBaht(totalLine)}'),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // ===== Cashier Screen with Built-in Numeric Keypad =====
  void _openCashierSheet() {
    String method = 'cash';
    String numMode = 'cash'; // 'cash' | 'discount'
    String cashStr = _cartTotal > 0 ? _cartTotal.toStringAsFixed(0) : '0';
    String discountStr = _discount > 0 ? _discount.toStringAsFixed(0) : '0';

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (sheetCtx) {
        return StatefulBuilder(
          builder: (ctx, setSheetState) {
            final discountVal = (double.tryParse(discountStr) ?? 0).clamp(0.0, _cartSubtotal);
            final netTotal = (_cartSubtotal - discountVal).clamp(0.0, double.infinity);
            final cashReceived = double.tryParse(cashStr) ?? 0;
            final change = cashReceived - netTotal;

            void pressKey(String k) {
              setSheetState(() {
                String current = numMode == 'cash' ? cashStr : discountStr;
                if (k == 'C') {
                  current = '0';
                } else if (k == '⌫') {
                  current = current.length <= 1 ? '0' : current.substring(0, current.length - 1);
                } else if (k == '.') {
                  if (!current.contains('.')) current += '.';
                } else {
                  if (current == '0') {
                    current = (k == '00') ? '0' : k;
                  } else {
                    current += k;
                  }
                }
                if (numMode == 'cash') {
                  cashStr = current;
                } else {
                  discountStr = current;
                  _discount = (double.tryParse(discountStr) ?? 0).clamp(0.0, _cartSubtotal);
                }
              });
            }

            Widget keyBtn(String label, {Color? bg, Color? fg}) {
              return Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(3),
                  child: Material(
                    color: bg ?? Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => pressKey(label),
                      child: Container(
                        height: 46,
                        alignment: Alignment.center,
                        child: Text(
                          label,
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: fg ?? const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }

            return Scaffold(
              appBar: AppBar(
                title: Text('หน้าแคชเชียร์ ($_cartCount รายการ)'),
                actions: [
                  if (_cart.isNotEmpty)
                    TextButton(
                      onPressed: () {
                        setState(() {
                          _cart.clear();
                          _discount = 0;
                        });
                        Navigator.pop(sheetCtx);
                      },
                      child: const Text('ล้างตะกร้า', style: TextStyle(color: Colors.white)),
                    ),
                ],
              ),
              body: Column(
                children: [
                  // Cart items summary
                  Expanded(
                    child: _cart.isEmpty
                        ? const Center(child: Text('ยังไม่มีสินค้าในตะกร้า'))
                        : ListView.separated(
                            padding: const EdgeInsets.all(12),
                            itemCount: _cart.length,
                            separatorBuilder: (_, __) => const Divider(height: 12),
                            itemBuilder: (_, i) {
                              final item = _cart[i];
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  buildProductImage(item.product, size: 46, radius: 10),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(item.product.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                                        if (item.toppings.isNotEmpty)
                                          Text(
                                            '+ ${item.toppings.map((t) => t.name).join(', ')}',
                                            style: const TextStyle(fontSize: 12, color: Color(0xFF2563EB)),
                                          ),
                                        if (item.note.isNotEmpty)
                                          Text(
                                            'หมายเหตุ: ${item.note}',
                                            style: const TextStyle(fontSize: 12, color: Colors.orange),
                                          ),
                                        Text(
                                          '${formatBaht(item.unitPrice)} × ${item.qty} = ${formatBaht(item.subtotal)}',
                                          style: const TextStyle(fontSize: 12, color: Colors.black54),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.remove_circle_outline),
                                        onPressed: () {
                                          setState(() => _updateCartQty(item.lineId, -1));
                                          setSheetState(() {
                                            final nextNet = (_cartSubtotal - _discount).clamp(0.0, double.infinity);
                                            cashStr = nextNet.toStringAsFixed(0);
                                          });
                                        },
                                      ),
                                      Text('${item.qty}', style: const TextStyle(fontWeight: FontWeight.bold)),
                                      IconButton(
                                        visualDensity: VisualDensity.compact,
                                        icon: const Icon(Icons.add_circle_outline),
                                        onPressed: () {
                                          setState(() => _updateCartQty(item.lineId, 1));
                                          setSheetState(() {
                                            final nextNet = (_cartSubtotal - _discount).clamp(0.0, double.infinity);
                                            cashStr = nextNet.toStringAsFixed(0);
                                          });
                                        },
                                      ),
                                    ],
                                  ),
                                ],
                              );
                            },
                          ),
                  ),
                  // Bottom cashier keypad panel
                  Container(
                    padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                    decoration: const BoxDecoration(
                      color: Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: SegmentedButton<String>(
                                segments: const [
                                  ButtonSegment(value: 'cash', label: Text('เงินสด'), icon: Icon(Icons.money, size: 16)),
                                  ButtonSegment(value: 'promptpay', label: Text('พร้อมเพย์'), icon: Icon(Icons.qr_code, size: 16)),
                                ],
                                selected: {method},
                                onSelectionChanged: (s) => setSheetState(() => method = s.first),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        // Total + Change Display
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Column(
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    'ยอดสุทธิ (ลด ${formatBaht(discountVal)})',
                                    style: const TextStyle(fontSize: 13, color: Colors.black54),
                                  ),
                                  Text(
                                    formatBaht(netTotal),
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.bold,
                                      color: Color(0xFF2563EB),
                                    ),
                                  ),
                                ],
                              ),
                              if (method == 'cash') ...[
                                const Divider(height: 10),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      numMode == 'cash' ? 'รับเงิน: ${formatBaht(cashReceived)}' : 'ส่วนลด: ${formatBaht(discountVal)}',
                                      style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                                    ),
                                    Text(
                                      change >= 0 ? 'ทอน ${formatBaht(change)}' : 'ขาด ${formatBaht(-change)}',
                                      style: TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                        color: change >= 0 ? const Color(0xFF2563EB) : Colors.red,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                        if (method == 'cash') ...[
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: ChoiceChip(
                                  label: const Text('ป้อนรับเงิน'),
                                  selected: numMode == 'cash',
                                  onSelected: (_) => setSheetState(() => numMode = 'cash'),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: ChoiceChip(
                                  label: const Text('ป้อนส่วนลด'),
                                  selected: numMode == 'discount',
                                  onSelected: (_) => setSheetState(() => numMode = 'discount'),
                                ),
                              ),
                              const SizedBox(width: 6),
                              ActionChip(
                                label: const Text('พอดี'),
                                onPressed: () => setSheetState(() => cashStr = netTotal.toStringAsFixed(0)),
                              ),
                              const SizedBox(width: 4),
                              ActionChip(
                                label: const Text('100'),
                                onPressed: () => setSheetState(() => cashStr = '100'),
                              ),
                              const SizedBox(width: 4),
                              ActionChip(
                                label: const Text('500'),
                                onPressed: () => setSheetState(() => cashStr = '500'),
                              ),
                              const SizedBox(width: 4),
                              ActionChip(
                                label: const Text('1000'),
                                onPressed: () => setSheetState(() => cashStr = '1000'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Row(children: [keyBtn('7'), keyBtn('8'), keyBtn('9'), keyBtn('⌫', bg: const Color(0xFFFEE2E2), fg: Colors.red)]),
                          Row(children: [keyBtn('4'), keyBtn('5'), keyBtn('6'), keyBtn('C', bg: const Color(0xFFFEF3C7), fg: Colors.orange)]),
                          Row(children: [keyBtn('1'), keyBtn('2'), keyBtn('3'), keyBtn('.')]),
                          Row(children: [keyBtn('00'), keyBtn('0'), Expanded(
                            flex: 2,
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: FilledButton.icon(
                                style: FilledButton.styleFrom(
                                  backgroundColor: const Color(0xFF2563EB),
                                  minimumSize: const Size.fromHeight(46),
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                ),
                                onPressed: (_cart.isEmpty || change < 0)
                                    ? null
                                    : () async {
                                        setState(() => _discount = discountVal);
                                        Navigator.pop(sheetCtx);
                                        await _completeOrder(
                                          method: method,
                                          cashReceived: cashReceived,
                                          change: change,
                                        );
                                      },
                                icon: const Icon(Icons.check_circle_outline),
                                label: const Text('ยืนยันขาย', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                              ),
                            ),
                          )]),
                        ] else ...[
                          const SizedBox(height: 10),
                          Container(
                            width: double.infinity,
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: const Color(0xFFEFF6FF),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: const Color(0xFFBFDBFE)),
                            ),
                            child: const Column(
                              children: [
                                Icon(Icons.qr_code_2, size: 84, color: Color(0xFF1D4ED8)),
                                Text('PromptPay QR — ตรวจสอบยอดก่อนยืนยัน', style: TextStyle(fontWeight: FontWeight.bold)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 10),
                          SizedBox(
                            width: double.infinity,
                            child: FilledButton.icon(
                              style: FilledButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                minimumSize: const Size.fromHeight(48),
                              ),
                              onPressed: _cart.isEmpty
                                  ? null
                                  : () async {
                                      setState(() => _discount = discountVal);
                                      Navigator.pop(sheetCtx);
                                      await _completeOrder(
                                        method: method,
                                        cashReceived: netTotal,
                                        change: 0,
                                      );
                                    },
                              icon: const Icon(Icons.check_circle_outline),
                              label: const Text('ยืนยันการรับเงินพร้อมเพย์', style: TextStyle(fontWeight: FontWeight.bold)),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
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
              price: c.unitPrice,
              cost: c.product.cost,
              toppings: c.toppings.map((t) => t.name).toList(),
              note: c.note,
            ))
        .toList();
    final totalCost = _cart.fold(0.0, (sum, c) => sum + c.totalCost);

    final int ptsEarned = (_selectedMember != null && _shop.bahtPerPoint > 0)
        ? (_cartTotal ~/ _shop.bahtPerPoint)
        : 0;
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
      orderType: _orderType,
      tableNo: _orderType == 'dine_in' ? _tableNo : '',
      serviceCharge: _cartServiceCharge,
      vatAmount: _cartVat,
      memberName: _selectedMember?.name ?? '',
      memberPhone: _selectedMember?.phone ?? '',
      pointsEarned: ptsEarned,
    );

    setState(() {
      for (final item in _cart) {
        final idx = _products.indexWhere((p) => p.id == item.product.id);
        if (idx >= 0) {
          _products[idx].stock = (_products[idx].stock - item.qty).clamp(0, 999999);
        }
      }
      if (_selectedMember != null && ptsEarned > 0) {
        final mIdx = _members.indexWhere((m) => m.id == _selectedMember!.id);
        if (mIdx >= 0) _members[mIdx].points += ptsEarned;
      }
      _orders.insert(0, order);
      _cart.clear();
      _discount = 0;
      _tableNo = '';
      _selectedMember = null;
    });

    await _saveProducts();
    await _saveOrders();
    final lowNow = _products.where((p) => p.stock <= 5).toList();
    if (lowNow.isNotEmpty) {
      _showLocalNotification(
        'เตือนสินค้าใกล้หมด (${lowNow.length} รายการ)',
        lowNow.take(3).map((p) => '${p.name} (เหลือ ${p.stock})').join(', '),
        id: 2001,
      );
    }
    if (ptsEarned > 0) await _saveMembers();

    if (mounted) {
      _showReceiptPreviewDialog(order);
    }
  }

  SaleOrder _sampleOrder() => SaleOrder(
        id: 'TEST-001',
        createdAt: DateTime.now(),
        items: [
          SaleItem(name: 'อเมริกาโน่เย็น', qty: 1, price: 55, cost: 20, toppings: ['ช็อตกาแฟเพิ่ม'], note: 'หวานน้อย'),
          SaleItem(name: 'ครัวซองต์เนยสด', qty: 2, price: 65, cost: 28),
        ],
        subtotal: 185,
        discount: 10,
        total: 175,
        totalCost: 76,
        paymentMethod: 'cash',
        cashReceived: 200,
        change: 25,
      );

  // ===== Receipt Preview Dialog (Before Printing!) =====
  void _showReceiptPreviewDialog(SaleOrder order) {
    final previewWidth = _printer.paperWidth == 80 ? 320.0 : 250.0;
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.receipt_long, color: Color(0xFF2563EB)),
            SizedBox(width: 8),
            Expanded(child: Text('พรีวิวใบเสร็จก่อนพิมพ์')),
          ],
        ),
        content: SingleChildScrollView(
          child: Center(
            child: Container(
              width: previewWidth,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: const Color(0xFFCBD5E1)),
                boxShadow: const [BoxShadow(color: Color(0x14000000), blurRadius: 8, offset: Offset(0, 2))],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (_printer.showStoreInfo) ...[
                    Text(
                      _printer.storeName,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: _printer.fontSize + 4, fontWeight: FontWeight.bold),
                    ),
                    if (_printer.storeAddress.isNotEmpty)
                      Text(_printer.storeAddress, textAlign: TextAlign.center, style: TextStyle(fontSize: _printer.fontSize - 1)),
                    if (_printer.storePhone.isNotEmpty)
                      Text('โทร: ${_printer.storePhone}', textAlign: TextAlign.center, style: TextStyle(fontSize: _printer.fontSize - 1)),
                    if (_printer.taxId.isNotEmpty)
                      Text('เลขผู้เสียภาษี: ${_printer.taxId}', textAlign: TextAlign.center, style: TextStyle(fontSize: _printer.fontSize - 1)),
                    const Divider(),
                  ],
                  if (_printer.showOrderId)
                    Text('บิล: ${order.id}', style: TextStyle(fontSize: _printer.fontSize)),
                  if (_printer.showDateTime)
                    Text('วันที่: ${formatDateTime(order.createdAt)}', style: TextStyle(fontSize: _printer.fontSize - 1, color: Colors.black54)),
                  const Divider(),
                  ...order.items.map((it) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(child: Text('${it.name} x${it.qty}', style: TextStyle(fontSize: _printer.fontSize))),
                                Text(formatBaht(it.price * it.qty), style: TextStyle(fontSize: _printer.fontSize)),
                              ],
                            ),
                            if (_printer.showToppings && it.toppings.isNotEmpty)
                              Text('  + ${it.toppings.join(', ')}', style: TextStyle(fontSize: _printer.fontSize - 1, color: Colors.black54)),
                            if (_printer.showItemNote && it.note.isNotEmpty)
                              Text('  * ${it.note}', style: TextStyle(fontSize: _printer.fontSize - 1, color: Colors.black54)),
                          ],
                        ),
                      )),
                  const Divider(),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('รวม', style: TextStyle(fontSize: _printer.fontSize)),
                      Text(formatBaht(order.subtotal), style: TextStyle(fontSize: _printer.fontSize)),
                    ],
                  ),
                  if (order.discount > 0)
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('ส่วนลด', style: TextStyle(fontSize: _printer.fontSize)),
                        Text('-${formatBaht(order.discount)}', style: TextStyle(fontSize: _printer.fontSize)),
                      ],
                    ),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('ยอดสุทธิ', style: TextStyle(fontSize: _printer.fontSize + 2, fontWeight: FontWeight.bold)),
                      Text(formatBaht(order.total), style: TextStyle(fontSize: _printer.fontSize + 2, fontWeight: FontWeight.bold)),
                    ],
                  ),
                  if (_printer.showPaymentDetail) ...[
                    const SizedBox(height: 4),
                    Text(
                      order.paymentMethod == 'cash' ? 'ชำระโดย: เงินสด' : 'ชำระโดย: พร้อมเพย์/โอน',
                      style: TextStyle(fontSize: _printer.fontSize - 1),
                    ),
                    if (order.paymentMethod == 'cash' && _printer.showCashChange)
                      Text(
                        'รับ ${formatBaht(order.cashReceived)} / ทอน ${formatBaht(order.change)}',
                        style: TextStyle(fontSize: _printer.fontSize - 1),
                      ),
                  ],
                  if (_printer.showFooter && _printer.footerText.isNotEmpty) ...[
                    const Divider(),
                    Text(
                      _printer.footerText,
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: _printer.fontSize - 1),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ปิด')),
          FilledButton.icon(
            onPressed: _printing
                ? null
                : () async {
                    Navigator.pop(ctx);
                    await _printReceipt(order);
                  },
            icon: const Icon(Icons.print),
            label: Text('พิมพ์ (${_printer.copies} ใบ)'),
          ),
        ],
      ),
    );
  }

  Future<bool> _ensureBluetoothPermission() async {
    if (!Platform.isAndroid) return true;
    final statuses = await [
      Permission.bluetoothConnect,
      Permission.bluetoothScan,
    ].request();

    final connect = statuses[Permission.bluetoothConnect];
    final scan = statuses[Permission.bluetoothScan];

    // On Android 12+ (API 31+), bluetoothConnect is required.
    // On older Android, these may return granted automatically.
    final ok = (connect == null || connect.isGranted || connect.isLimited) &&
        (scan == null || scan.isGranted || scan.isLimited);

    if (ok) return true;

    final permanentlyDenied =
        (connect?.isPermanentlyDenied ?? false) || (scan?.isPermanentlyDenied ?? false);

    if (mounted) {
      if (permanentlyDenied) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('กรุณาเปิดสิทธิ์ "อุปกรณ์ใกล้เคียง (Nearby devices)" ในตั้งค่าแอป'),
            action: SnackBarAction(
              label: 'เปิดตั้งค่า',
              onPressed: () => openAppSettings(),
            ),
          ),
        );
      } else {
        _toast('กรุณากดอนุญาตสิทธิ์ "อุปกรณ์ใกล้เคียง" เพื่อเชื่อมต่อเครื่องพิมพ์บลูทูธ');
      }
    }
    return false;
  }

  Future<void> _loadPairedBtPrinters() async {
    setState(() => _btBusy = true);
    try {
      final hasPerm = await _ensureBluetoothPermission();
      if (!hasPerm) return;

      final enabled = await PrintBluetoothThermal.bluetoothEnabled;
      final list = await PrintBluetoothThermal.pairedBluetooths;
      final status = await PrintBluetoothThermal.connectionStatus;

      setState(() {
        _btDevices = list;
        _btConnected = status;
      });

      if (!enabled && list.isEmpty) {
        _toast('กรุณาเปิดบลูทูธ และตรวจสอบว่าได้จับคู่เครื่องพิมพ์แล้ว');
      } else if (list.isEmpty) {
        _toast('ไม่พบเครื่องพิมพ์บลูทูธที่จับคู่ไว้ (กรุณา Pair ในตั้งค่ามือถือก่อน)');
      }
    } catch (e) {
      _toast('ค้นหาเครื่องพิมพ์ไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _btBusy = false);
    }
  }

  Future<void> _connectBtPrinter(BluetoothInfo device) async {
    setState(() => _btBusy = true);
    try {
      final hasPerm = await _ensureBluetoothPermission();
      if (!hasPerm) return;
      final ok = await PrintBluetoothThermal.connect(macPrinterAddress: device.macAdress);
      setState(() {
        _btConnected = ok;
        if (ok) {
          _printer.bluetoothMac = device.macAdress;
          _printer.bluetoothName = device.name;
        }
      });
      if (ok) {
        await _savePrinter();
        _toast('เชื่อมต่อ ${device.name} สำเร็จ');
      } else {
        _toast('เชื่อมต่อ ${device.name} ไม่สำเร็จ');
      }
    } catch (e) {
      _toast('เชื่อมต่อผิดพลาด: $e');
    } finally {
      if (mounted) setState(() => _btBusy = false);
    }
  }

  Future<void> _disconnectBtPrinter() async {
    setState(() => _btBusy = true);
    try {
      await PrintBluetoothThermal.disconnect;
      setState(() => _btConnected = false);
      _toast('ตัดการเชื่อมต่อบลูทูธแล้ว');
    } catch (_) {} finally {
      if (mounted) setState(() => _btBusy = false);
    }
  }

  Future<Uint8List> _buildReceiptPdfBytes(SaleOrder order) async {
    final font = await PdfGoogleFonts.notoSansThaiRegular();
    final fontBold = await PdfGoogleFonts.notoSansThaiBold();
    final widthPt = (_printer.paperWidth == 80 ? 80 : 58) * PdfPageFormat.mm;
    final extraLines = order.items.fold<int>(0, (sum, it) {
      int n = 1;
      if (_printer.showToppings && it.toppings.isNotEmpty) n++;
      if (_printer.showItemNote && it.note.isNotEmpty) n++;
      return sum + n;
    });
    final estHeightMm = (55 + extraLines * 8 + (_printer.showStoreInfo ? 22 : 0) + (_printer.showFooter ? 14 : 0)).toDouble();
    final pageFormat = PdfPageFormat(widthPt, estHeightMm * PdfPageFormat.mm, marginAll: 3 * PdfPageFormat.mm);

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: pageFormat,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (_printer.showStoreInfo) ...[
              pw.Text(_printer.storeName, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: fontBold, fontSize: _printer.fontSize + 3)),
              if (_printer.storeAddress.isNotEmpty)
                pw.Text(_printer.storeAddress, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
              if (_printer.storePhone.isNotEmpty)
                pw.Text('โทร: ${_printer.storePhone}', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
              if (_printer.taxId.isNotEmpty)
                pw.Text('เลขผู้เสียภาษี: ${_printer.taxId}', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
              pw.Divider(),
            ],
            if (_printer.showOrderId)
              pw.Text('บิล: ${order.id}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
            if (_printer.showDateTime)
              pw.Text('วันที่: ${formatDateTime(order.createdAt)}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
            pw.Divider(),
            ...order.items.map((it) => pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Expanded(child: pw.Text('${it.name} x${it.qty}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize))),
                        pw.Text(formatBaht(it.price * it.qty), style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
                      ],
                    ),
                    if (_printer.showToppings && it.toppings.isNotEmpty)
                      pw.Text(' + ${it.toppings.join(', ')}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
                    if (_printer.showItemNote && it.note.isNotEmpty)
                      pw.Text(' * ${it.note}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
                  ],
                )),
            pw.Divider(),
            if (order.discount > 0)
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('ส่วนลด', style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
                  pw.Text('-${formatBaht(order.discount)}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
                ],
              ),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('ยอดสุทธิ', style: pw.TextStyle(font: fontBold, fontSize: _printer.fontSize + 2)),
                pw.Text(formatBaht(order.total), style: pw.TextStyle(font: fontBold, fontSize: _printer.fontSize + 2)),
              ],
            ),
            if (_printer.showPaymentDetail) ...[
              pw.SizedBox(height: 3),
              pw.Text(
                order.paymentMethod == 'cash' ? 'ชำระโดย: เงินสด' : 'ชำระโดย: พร้อมเพย์/โอน',
                style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1),
              ),
              if (order.paymentMethod == 'cash' && _printer.showCashChange)
                pw.Text(
                  'รับ ${formatBaht(order.cashReceived)} / ทอน ${formatBaht(order.change)}',
                  style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1),
                ),
            ],
            if (_printer.showFooter && _printer.footerText.isNotEmpty) ...[
              pw.Divider(),
              pw.Text(_printer.footerText, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
            ],
            pw.SizedBox(height: 10),
          ],
        ),
      ),
    );
    return doc.save();
  }

  Future<List<int>> _pdfBytesToEscPosRaster(Uint8List pdfBytes) async {
    final targetWidthDots = _printer.paperWidth == 80 ? 576 : 384;
    final builder = BytesBuilder();
    builder.add([0x1B, 0x40]); // ESC @ init
    if (_printer.openDrawer) {
      builder.add([0x1B, 0x70, 0x00, 0x19, 0xFA]);
    }

    await for (final page in Printing.raster(pdfBytes, dpi: 180)) {
      final w = page.width;
      final h = page.height;
      final rgba = page.pixels;
      final outW = w > targetWidthDots ? targetWidthDots : w;
      final bytesPerRow = (outW + 7) ~/ 8;

      bool rowHasInk(int y) {
        for (int x = 0; x < outW; x++) {
          final idx = (y * w + x) * 4;
          if (rgba[idx + 3] > 128) {
            final lum = 0.299 * rgba[idx] + 0.587 * rgba[idx + 1] + 0.114 * rgba[idx + 2];
            if (lum < 190) return true;
          }
        }
        return false;
      }

      // Trim blank top/bottom whitespace so we don't waste paper or buffer
      int topY = 0;
      while (topY < h && !rowHasInk(topY)) {
        topY++;
      }
      int botY = h - 1;
      while (botY > topY && !rowHasInk(botY)) {
        botY--;
      }
      if (topY >= botY) {
        break;
      }

      // Send in small 24-row bands (works on cheap 58mm/80mm thermal printers!)
      const int bandHeight = 24;
      for (int yStart = topY; yStart <= botY; yStart += bandHeight) {
        final bandRows = (yStart + bandHeight <= botY + 1) ? bandHeight : (botY + 1 - yStart);
        builder.add([
          0x1D, 0x76, 0x30, 0x00,
          bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF,
          bandRows & 0xFF, (bandRows >> 8) & 0xFF,
        ]);

        for (int dy = 0; dy < bandRows; dy++) {
          final y = yStart + dy;
          for (int bx = 0; bx < bytesPerRow; bx++) {
            int b = 0;
            for (int bit = 0; bit < 8; bit++) {
              final x = bx * 8 + bit;
              if (x < outW) {
                final idx = (y * w + x) * 4;
                final a = rgba[idx + 3];
                if (a > 128) {
                  final lum = 0.299 * rgba[idx] + 0.587 * rgba[idx + 1] + 0.114 * rgba[idx + 2];
                  if (lum < 190) {
                    b |= (1 << (7 - bit));
                  }
                }
              }
            }
            builder.addByte(b);
          }
        }
      }
      break;
    }

    builder.add([0x0A, 0x0A, 0x0A, 0x0A]);
    if (_printer.autoCut) {
      builder.add([0x1D, 0x56, 0x41, 0x03]);
    }
    return builder.toBytes();
  }

  Future<bool> _ensureBlePermission() async {
    try {
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
        Permission.locationWhenInUse,
      ].request();
      final scanOk = statuses[Permission.bluetoothScan]?.isGranted ?? true;
      final connOk = statuses[Permission.bluetoothConnect]?.isGranted ?? true;
      return scanOk && connOk;
    } catch (_) {
      return true;
    }
  }

  Future<void> _scanBlePrinters() async {
    setState(() {
      _bleBusy = true;
      _bleDevices = [];
    });
    try {
      final ok = await _ensureBlePermission();
      if (!ok) throw Exception('ยังไม่ได้รับสิทธิ์ Bluetooth / Location สำหรับสแกน BLE');
      final results = <String, fbp.ScanResult>{};
      final sub = fbp.FlutterBluePlus.onScanResults.listen((list) {
        for (final r in list) {
          final id = r.device.remoteId.str;
          results[id] = r;
        }
        if (mounted) {
          final sorted = results.values.toList()
            ..sort((a, b) {
              final aHasName = a.device.platformName.isNotEmpty || a.advertisementData.advName.isNotEmpty;
              final bHasName = b.device.platformName.isNotEmpty || b.advertisementData.advName.isNotEmpty;
              if (aHasName != bHasName) return aHasName ? -1 : 1;
              return b.rssi.compareTo(a.rssi);
            });
          setState(() => _bleDevices = sorted);
        }
      });
      await fbp.FlutterBluePlus.startScan(timeout: const Duration(seconds: 6));
      await Future<void>.delayed(const Duration(seconds: 6));
      await fbp.FlutterBluePlus.stopScan();
      await sub.cancel();
      if (_bleDevices.isEmpty) {
        _toast('ไม่พบเครื่องพิมพ์ BLE — ลองเปิดเครื่องพิมพ์และเปิด GPS/Bluetooth');
      } else {
        _toast('พบอุปกรณ์ BLE ${_bleDevices.length} เครื่อง');
      }
    } catch (e) {
      _toast('สแกน BLE ไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _bleBusy = false);
    }
  }

  Future<void> _connectBlePrinter(fbp.BluetoothDevice device, String displayName) async {
    setState(() => _bleBusy = true);
    try {
      if (_bleDevice != null && _bleDevice!.remoteId != device.remoteId) {
        try {
          await _bleDevice!.disconnect();
        } catch (_) {}
      }
      await device.connect(timeout: const Duration(seconds: 12), autoConnect: false);
      int mtu = 23;
      try {
        mtu = await device.requestMtu(247);
      } catch (_) {
        mtu = 23;
      }
      final services = await device.discoverServices();
      fbp.BluetoothCharacteristic? bestChar;
      int bestScore = -1;
      final preferredHints = ['18f0', '49535343', 'e7810a71', 'ffe0', 'ff00', '2af1', 'ffe1', 'bef8d6c9'];

      for (final svc in services) {
        final sUuid = svc.uuid.toString().toLowerCase();
        for (final ch in svc.characteristics) {
          final canWriteNoResp = ch.properties.writeWithoutResponse;
          final canWrite = ch.properties.write;
          if (!canWriteNoResp && !canWrite) continue;
          final cUuid = ch.uuid.toString().toLowerCase();
          int score = canWriteNoResp ? 10 : 5;
          for (final h in preferredHints) {
            if (sUuid.contains(h) || cUuid.contains(h)) score += 20;
          }
          if (score > bestScore) {
            bestScore = score;
            bestChar = ch;
          }
        }
      }
      if (bestChar == null) {
        await device.disconnect();
        throw Exception('ไม่พบ Write Characteristic บนเครื่องพิมพ์ BLE นี้');
      }

      _bleDevice = device;
      _bleWriteChar = bestChar;
      _bleMtu = mtu;
      _bleWriteUuid = bestChar.uuid.toString();
      _printer.bluetoothMac = device.remoteId.str;
      _printer.bluetoothName = displayName.isNotEmpty ? displayName : device.remoteId.str;
      await _savePrinter();
      if (mounted) {
        setState(() => _bleConnected = true);
      }
      _toast('เชื่อม BLE สำเร็จ: ${_printer.bluetoothName} (MTU $mtu)');
    } catch (e) {
      if (mounted) setState(() => _bleConnected = false);
      _toast('เชื่อม BLE ไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _bleBusy = false);
    }
  }

  Future<void> _disconnectBlePrinter() async {
    try {
      await _bleDevice?.disconnect();
    } catch (_) {}
    _bleWriteChar = null;
    if (mounted) setState(() => _bleConnected = false);
    _toast('ตัดการเชื่อมต่อ BLE แล้ว');
  }

  Future<bool> _writeBleBytesChunked(List<int> bytes, {String label = ''}) async {
    final ch = _bleWriteChar;
    if (ch == null || _bleDevice == null) {
      throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์ BLE กรุณาสแกนและกดเชื่อมต่อก่อน');
    }
    final int maxPayload = (_bleMtu - 3).clamp(20, 240);
    final bool withoutResp = ch.properties.writeWithoutResponse;
    final int speed = _printer.btPrintSpeed.clamp(1, 5);
    final int chunkSize = (speed >= 4 ? maxPayload : _printer.btChunkSize.clamp(20, maxPayload));
    final int delayMs = speed >= 5
        ? (withoutResp ? 2 : 6)
        : (speed == 4 ? (withoutResp ? 4 : 10) : _printer.btChunkDelayMs.clamp(4, 60));

    for (int i = 0; i < bytes.length; i += chunkSize) {
      final int end = (i + chunkSize < bytes.length) ? i + chunkSize : bytes.length;
      final chunk = bytes.sublist(i, end);
      bool ok = false;
      for (int attempt = 0; attempt <= _printer.btRetryCount.clamp(0, 3); attempt++) {
        try {
          await ch.write(chunk, withoutResponse: withoutResp);
          ok = true;
          break;
        } catch (_) {
          await Future<void>.delayed(Duration(milliseconds: 25 + attempt * 35));
        }
      }
      if (!ok) {
        throw Exception('ส่งข้อมูล BLE ไม่สำเร็จ ($label • $end/${bytes.length} B)');
      }
      if (end < bytes.length && delayMs > 0) {
        await Future<void>.delayed(Duration(milliseconds: delayMs));
      }
    }
    return true;
  }

  Future<bool> _writeBtBytesChunked(List<int> bytes, {String label = ''}) async {
    if (_printer.connectionType == 'ble') {
      return _writeBleBytesChunked(bytes, label: label);
    }
    final int chunkSize = _printer.btChunkSize.clamp(32, 512);
    final int chunkDelay = _printer.btChunkDelayMs.clamp(5, 200);
    final int maxRetries = _printer.btRetryCount.clamp(0, 5);

    for (int i = 0; i < bytes.length; i += chunkSize) {
      final int end = (i + chunkSize < bytes.length) ? i + chunkSize : bytes.length;
      final List<int> chunk = bytes.sublist(i, end);

      bool sent = false;
      bool lastConn = true;
      for (int attempt = 0; attempt <= maxRetries; attempt++) {
        lastConn = await PrintBluetoothThermal.connectionStatus;
        if (!lastConn && _printer.bluetoothMac.isNotEmpty) {
          lastConn = await PrintBluetoothThermal.connect(macPrinterAddress: _printer.bluetoothMac);
          if (mounted) setState(() => _btConnected = lastConn);
          if (lastConn) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
        }
        if (lastConn) {
          sent = await PrintBluetoothThermal.writeBytes(chunk);
        }
        if (sent) break;
        // Backoff before retrying so tiny thermal printer buffer can drain
        await Future<void>.delayed(Duration(milliseconds: 100 + attempt * 80));
      }
      if (!sent) {
        final modeLabel = _btModeShortLabel(_printer.btPrintMode);
        final reason = lastConn ? 'เครื่องปฏิเสธข้อมูล' : 'บลูทูธหลุดการเชื่อมต่อ';
        throw Exception(
          'ส่งข้อมูลขาดกลางคัน [$reason] ($modeLabel • ${label.isNotEmpty ? '$label • ' : ''}$end/${bytes.length} B)',
        );
      }
      if (end < bytes.length && chunkDelay > 0) {
        await Future<void>.delayed(Duration(milliseconds: chunkDelay));
      }
    }
    return true;
  }

  String _btModeShortLabel(String mode) {
    switch (mode) {
      case 'bitmap_raw_gs_v0_full':
        return 'Bitmap เต็มใบ';
      case 'bitmap_star_raster':
        return 'Star Graphic';
      case 'bitmap_dither_gs_v0':
        return 'Bitmap Dither';
      case 'raster_gs_v0_1row':
        return 'GS v 0 (1px)';
      case 'raster_esc_star':
      case 'raster_esc_star_24':
        return 'ESC * (24-dot)';
      case 'raster_esc_star_8':
        return 'ESC * (8-dot)';
      case 'text_tis620':
        return 'TIS-620 (1-Pass)';
      case 'text_tis620_3pass':
        return 'TIS-620 (3-Pass)';
      case 'text_ascii':
        return 'ASCII';
      default:
        return 'GS v 0';
    }
  }

  int _effectiveCols() {
    if (_printer.btCharsPerLine > 0) return _printer.btCharsPerLine;
    return _printer.paperWidth == 80 ? 48 : 32;
  }

  String _nl() => _printer.btUseCrLf ? '\r\n' : '\n';

  bool _isThaiCombining(int rune) {
    return rune == 0x0E31 || // ั
        (rune >= 0x0E34 && rune <= 0x0E3A) || // ิ ี ึ ื ุ ู ฺ
        (rune >= 0x0E47 && rune <= 0x0E4E); // ็ ่ ้ ๊ ๋ ์ ํ ๎
  }

  bool _isThaiUpper(int rune) {
    return rune == 0x0E31 ||
        (rune >= 0x0E34 && rune <= 0x0E37) ||
        (rune >= 0x0E47 && rune <= 0x0E4E);
  }

  bool _isThaiLower(int rune) {
    return rune >= 0x0E38 && rune <= 0x0E3A;
  }

  int _visualThaiLength(String s) {
    int count = 0;
    for (final rune in s.runes) {
      if (!_isThaiCombining(rune)) count++;
    }
    return count;
  }

  String _truncateThaiVisual(String s, int maxCols) {
    final buf = StringBuffer();
    int vis = 0;
    for (final rune in s.runes) {
      if (_isThaiCombining(rune)) {
        if (vis > 0) buf.writeCharCode(rune);
      } else {
        if (vis >= maxCols) break;
        buf.writeCharCode(rune);
        vis++;
      }
    }
    return buf.toString();
  }

  ({String upper, String middle, String lower}) _splitThai3Pass(String line) {
    final upper = StringBuffer();
    final middle = StringBuffer();
    final lower = StringBuffer();

    final runes = line.runes.toList();
    int i = 0;
    while (i < runes.length) {
      final int r = runes[i];
      if (!_isThaiCombining(r)) {
        middle.writeCharCode(r);
        String upCell = ' ';
        String lowCell = ' ';
        int j = i + 1;
        while (j < runes.length && _isThaiCombining(runes[j])) {
          if (_isThaiUpper(runes[j])) {
            upCell = String.fromCharCode(runes[j]);
          } else if (_isThaiLower(runes[j])) {
            lowCell = String.fromCharCode(runes[j]);
          }
          j++;
        }
        upper.write(upCell);
        lower.write(lowCell);
        i = j;
      } else {
        i++;
      }
    }
    return (upper: upper.toString(), middle: middle.toString(), lower: lower.toString());
  }

  List<int> _encodeTis620(String text) {
    final out = <int>[];
    for (final rune in text.runes) {
      if (rune >= 0x20 && rune <= 0x7E) {
        out.add(rune);
      } else if (rune == 0x0A || rune == 0x0D) {
        out.add(rune);
      } else if (rune == 0x0E3F) {
        out.add(0xDF); // Thai Baht symbol
      } else if (rune >= 0x0E01 && rune <= 0x0E5B) {
        out.add(rune - 0x0D60);
      } else {
        out.add(0x20);
      }
    }
    return out;
  }

  static const List<List<String>> _kThaiToEngTerms = [
    ['อเมริกาโน่', 'Americano'],
    ['คาปูชิโน่', 'Cappuccino'],
    ['เอสเปรสโซ่', 'Espresso'],
    ['สตรอว์เบอร์รี', 'Strawberry'],
    ['ช็อกโกแลต', 'Chocolate'],
    ['ครัวซองต์', 'Croissant'],
    ['น้ำแข็งน้อย', 'Less Ice'],
    ['แยกน้ำแข็ง', 'Separate Ice'],
    ['ไม่หวาน', 'No Sugar'],
    ['หวานน้อย', 'Less Sweet'],
    ['หวานปกติ', 'Normal Sweet'],
    ['หวานมาก', 'Extra Sweet'],
    ['วิปครีม', 'Whip Cream'],
    ['ทานที่ร้าน', 'Dine-In'],
    ['กลับบ้าน', 'Takeaway'],
    ['เดลิเวอรี่', 'Delivery'],
    ['หมูกรอบ', 'Crispy Pork'],
    ['ไก่ทอด', 'Fried Chicken'],
    ['ข้าวผัด', 'Fried Rice'],
    ['กระเพรา', 'Pad Kra Pao'],
    ['กะเพรา', 'Pad Kra Pao'],
    ['ก๋วยเตี๋ยว', 'Noodles'],
    ['ส้มตำ', 'Som Tum'],
    ['ต้มยำ', 'Tom Yum'],
    ['ไข่ดาว', 'Fried Egg'],
    ['ไข่เจียว', 'Omelette'],
    ['น้ำส้ม', 'Orange Juice'],
    ['น้ำเปล่า', 'Water'],
    ['น้ำผึ้ง', 'Honey'],
    ['ชาเขียว', 'Green Tea'],
    ['ชาไทย', 'Thai Tea'],
    ['ชาเย็น', 'Thai Tea'],
    ['ชานม', 'Milk Tea'],
    ['มัทฉะ', 'Matcha'],
    ['ลาเต้', 'Latte'],
    ['มอคค่า', 'Mocha'],
    ['โกโก้', 'Cocoa'],
    ['กาแฟ', 'Coffee'],
    ['นมสด', 'Fresh Milk'],
    ['ไข่มุก', 'Boba'],
    ['มะนาว', 'Lemon'],
    ['โซดา', 'Soda'],
    ['ลิ้นจี่', 'Lychee'],
    ['พีช', 'Peach'],
    ['ขนมปัง', 'Bread'],
    ['โทสต์', 'Toast'],
    ['คุกกี้', 'Cookie'],
    ['เค้ก', 'Cake'],
    ['ทะเล', 'Seafood'],
    ['กุ้ง', 'Shrimp'],
    ['เนื้อ', 'Beef'],
    ['หมู', 'Pork'],
    ['ไก่', 'Chicken'],
    ['ปั่น', 'Frappe'],
    ['เย็น', 'Iced'],
    ['ร้อน', 'Hot'],
    ['โต๊ะ', 'Table '],
    ['พิเศษ', 'Large'],
    ['ธรรมดา', 'Regular'],
  ];

  String _thaiToAscii(String text, {String fallback = ''}) {
    String work = text;
    for (final pair in _kThaiToEngTerms) {
      if (work.contains(pair[0])) {
        work = work.replaceAll(pair[0], ' ${pair[1]} ');
      }
    }
    final buf = StringBuffer();
    for (final rune in work.runes) {
      if (rune >= 0x20 && rune <= 0x7E) {
        buf.writeCharCode(rune);
      } else if (rune == 0x0A || rune == 0x0D) {
        buf.writeCharCode(rune);
      } else if (rune == 0x0E3F) {
        buf.write('THB ');
      }
    }
    final cleaned = buf.toString().replaceAll(RegExp(r' +'), ' ').trim();
    if (cleaned.isEmpty) return fallback.isEmpty ? '-' : fallback;
    return cleaned;
  }

  String _toSafeAscii(String text) {
    return _thaiToAscii(text, fallback: '-');
  }

  String _asciiOrderType(SaleOrder order) {
    final raw = order.orderType;
    if (raw == 'dine_in') {
      final tbl = order.tableNo.trim();
      return tbl.isNotEmpty ? 'Dine-In (T$tbl)' : 'Dine-In';
    }
    if (raw == 'delivery') return 'Delivery';
    return 'Takeaway';
  }

  void _addTextLine(
    List<List<int>> packets,
    String text, {
    required bool useTis620,
    bool threePass = false,
    bool bold = false,
    bool doubleSize = false,
    bool center = false,
  }) {
    final String nl = _nl();
    List<int> enc(String s) => useTis620 ? _encodeTis620(s) : utf8.encode(_toSafeAscii(s));

    final bytes = <int>[];
    if (center) bytes.addAll([0x1B, 0x61, 0x01]);
    if (bold && _printer.btBoldHeaderTotal) bytes.addAll([0x1B, 0x45, 0x01]);
    if (doubleSize && _printer.btBoldHeaderTotal) bytes.addAll([0x1D, 0x21, 0x11]);

    if (useTis620 && threePass && text.runes.any(_isThaiCombining)) {
      final layers = _splitThai3Pass(text);
      final hasUp = layers.upper.trim().isNotEmpty;
      final hasLow = layers.lower.trim().isNotEmpty;
      // Tight line spacing for stacked 3-pass Thai
      bytes.addAll([0x1B, 0x33, 18]);
      if (hasUp) {
        bytes.addAll(enc(layers.upper));
        bytes.addAll(enc(nl));
      }
      bytes.addAll(enc(layers.middle));
      bytes.addAll(enc(nl));
      if (hasLow) {
        bytes.addAll(enc(layers.lower));
        bytes.addAll(enc(nl));
      }
      // Restore default line spacing
      bytes.addAll([0x1B, 0x32]);
    } else {
      bytes.addAll(enc(text));
      bytes.addAll(enc(nl));
    }

    if (doubleSize && _printer.btBoldHeaderTotal) bytes.addAll([0x1D, 0x21, 0x00]);
    if (bold && _printer.btBoldHeaderTotal) bytes.addAll([0x1B, 0x45, 0x00]);
    if (center) bytes.addAll([0x1B, 0x61, 0x00]);
    packets.add(bytes);
  }

  List<List<int>> _buildTextReceiptPackets(
    SaleOrder order, {
    required bool useTis620,
    bool threePass = false,
  }) {
    final bool isEnglishOnly = !useTis620 || _printer.receiptLanguage == 'en';
    final bool actuallyUseTis = !isEnglishOnly && useTis620;
    final int cols = _effectiveCols();
    final String sep = '-' * cols;
    final String dsep = '=' * cols;
    final packets = <List<int>>[];

    String clean(String s, {String fallback = ''}) =>
        actuallyUseTis ? s : _thaiToAscii(s, fallback: fallback);

    String twoCol(String left, String right, {int? colOverride}) {
      final int c = colOverride ?? cols;
      final l = actuallyUseTis ? left : _thaiToAscii(left, fallback: '-');
      final r = actuallyUseTis ? right : _thaiToAscii(right, fallback: '0');
      final lVis = actuallyUseTis ? _visualThaiLength(l) : l.length;
      final rVis = actuallyUseTis ? _visualThaiLength(r) : r.length;
      final space = c - lVis - rVis;
      if (space >= 1) return '$l${' ' * space}$r';
      final maxL = (c - rVis - 1).clamp(4, c);
      final truncL = actuallyUseTis
          ? _truncateThaiVisual(l, maxL)
          : l.substring(0, l.length < maxL ? l.length : maxL);
      return '$truncL $r';
    }

    // Init + optional cancel Chinese/GBK mode + drawer + Thai code page
    final init = <int>[0x1B, 0x40, if (_printer.btCancelChineseMode) ...[0x1C, 0x2E]];
    if (_printer.openDrawer) {
      init.addAll([0x1B, 0x70, 0x00, 0x19, 0xFA]);
    }
    if (actuallyUseTis && _printer.btCodePage >= 0) {
      init.addAll([0x1B, 0x74, _printer.btCodePage & 0xFF]);
    }
    packets.add(init);

    void line(String t, {bool bold = false, bool big = false, bool center = false}) {
      _addTextLine(
        packets,
        t,
        useTis620: actuallyUseTis,
        threePass: actuallyUseTis && threePass,
        bold: bold,
        doubleSize: big,
        center: center,
      );
    }

    // Standard Shop Header (fits 58mm/32 cols and 80mm/48 cols)
    if (_printer.showStoreInfo) {
      line(clean(_printer.storeName, fallback: 'ThaiPOS Cafe'), bold: true, big: true, center: true);
      if (_printer.storeAddress.isNotEmpty) {
        final addr = clean(_printer.storeAddress);
        if (addr != '-') line(addr, center: true);
      }
      if (_printer.storePhone.isNotEmpty) {
        final tel = clean(_printer.storePhone);
        if (tel != '-') line('Tel: $tel', center: true);
      }
      if (_printer.taxId.isNotEmpty) {
        final tax = clean(_printer.taxId);
        if (tax != '-') line('Tax ID: $tax', center: true);
      }
      line(isEnglishOnly ? 'RECEIPT' : 'RECEIPT / ใบเสร็จรับเงิน', bold: true, center: true);
      line(dsep);
    }

    // Order Metadata
    if (_printer.showOrderId) {
      line(twoCol('Receipt #', order.id), bold: true);
    }
    if (_printer.showDateTime) {
      line(twoCol('Date', formatDateTime(order.createdAt)));
    }
    line(twoCol('Order Type', isEnglishOnly ? _asciiOrderType(order) : '${_asciiOrderType(order)} (${order.orderTypeLabel})'));
    if (order.memberName.isNotEmpty) {
      final mName = clean(order.memberName, fallback: 'Member');
      line(twoCol('Member', '$mName (+${order.pointsEarned}p)'));
    }
    line(sep);

    // Items Table Header
    line(twoCol('ITEM', 'AMT'), bold: true);
    line(sep);

    int totalQty = 0;
    for (int idx = 0; idx < order.items.length; idx++) {
      final it = order.items[idx];
      totalQty += it.qty;
      final itemName = clean(it.name, fallback: 'Item ${idx + 1}');
      final priceStr = formatBaht(it.price * it.qty);
      line(twoCol('${it.qty}x $itemName', priceStr));
      if (_printer.showToppings && it.toppings.isNotEmpty) {
        final tops = it.toppings.map((t) => clean(t)).where((t) => t.isNotEmpty && t != '-').join(', ');
        if (tops.isNotEmpty) line('  + $tops');
      }
      if (_printer.showItemNote && it.note.isNotEmpty) {
        final nt = clean(it.note);
        if (nt.isNotEmpty && nt != '-') line('  * $nt');
      }
    }

    line(sep);
    line(twoCol('Items', '$totalQty'));
    line(twoCol('Subtotal', formatBaht(order.subtotal)));
    if (order.discount > 0) {
      line(twoCol('Discount', '-${formatBaht(order.discount)}'));
    }
    if (order.serviceCharge > 0) {
      line(twoCol('Service', formatBaht(order.serviceCharge)));
    }
    if (order.vatAmount > 0) {
      line(twoCol('VAT', formatBaht(order.vatAmount)));
    }
    line(dsep);

    // Double-size text is twice as wide -> use exact half column count when enabled
    final int totalCols = _printer.btBoldHeaderTotal ? (cols ~/ 2).clamp(12, cols) : cols;
    line(twoCol('TOTAL', formatBaht(order.total), colOverride: totalCols), bold: true, big: true);
    line(dsep);

    if (_printer.showPaymentDetail) {
      final payLabel = order.paymentMethod == 'cash' ? 'CASH' : 'TRANSFER / QR';
      line(twoCol('Payment', payLabel));
      if (order.paymentMethod == 'cash' && _printer.showCashChange) {
        line(twoCol('Cash Received', formatBaht(order.cashReceived)));
        line(twoCol('Change', formatBaht(order.change)));
      }
    }

    if (_printer.showFooter) {
      line(sep);
      final rawFooter = _printer.footerText.trim();
      final foot = isEnglishOnly
          ? _thaiToAscii(rawFooter, fallback: 'Thank you for your visit!')
          : (rawFooter.isEmpty ? 'Thank you for your visit! / ขอบคุณที่ใช้บริการ' : rawFooter);
      line(foot, center: true);
      if (isEnglishOnly) {
        line('Please come again', center: true);
      }
    }

    final feed = _printer.btFeedLines.clamp(1, 8);
    final tail = List<int>.filled(feed, 0x0A, growable: true);
    if (_printer.autoCut) {
      tail.addAll([0x1D, 0x56, 0x41, 0x03]);
    }
    packets.add(tail);
    return packets;
  }

  String? _btFontFamily() {
    switch (_printer.btFontStyle) {
      case 'serif':
        return 'serif';
      case 'mono':
        return 'monospace';
      default:
        return null;
    }
  }

  TextStyle _btTextStyle(double fs, {bool bold = false}) {
    final bool forceBold = _printer.btFontStyle == 'bold';
    return TextStyle(
      color: const Color(0xFF000000),
      fontFamily: _btFontFamily(),
      fontSize: fs,
      fontWeight: (bold || forceBold) ? FontWeight.bold : FontWeight.normal,
      height: _printer.btLineHeight.clamp(1.0, 1.8),
    );
  }

  Future<({Uint8List rgba, int widthPx, int heightPx})> _renderReceiptRgba(SaleOrder order) async {
    final int autoW = _printer.paperWidth == 80 ? 576 : 384;
    final int rawW = _printer.btCustomWidthPx > 0 ? _printer.btCustomWidthPx : autoW;
    // Align width to multiple of 8 for clean ESC/POS byte rows
    final int widthPx = (rawW ~/ 8) * 8;
    final double padX = _printer.btPaddingX.clamp(0.0, 28.0);
    final double contentW = (widthPx - (padX * 2)).clamp(120.0, widthPx.toDouble());
    final double baseFs = (_printer.fontSize * (_printer.paperWidth == 80 ? 2.15 : 1.9)).clamp(14.0, 38.0);
    final double headerDelta = _printer.btHeaderSizeDelta.clamp(0.0, 14.0);

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    double y = 12;
    final drawOps = <void Function(ui.Canvas)>[];

    void addText(
      String text, {
      double? size,
      bool bold = false,
      ui.TextAlign align = ui.TextAlign.left,
    }) {
      final tp = TextPainter(
        text: TextSpan(
          text: text,
          style: _btTextStyle(size ?? baseFs, bold: bold),
        ),
        textDirection: TextDirection.ltr,
        textAlign: align,
      )..layout(minWidth: contentW, maxWidth: contentW);
      final double drawY = y;
      drawOps.add((c) => tp.paint(c, Offset(padX, drawY)));
      y += tp.height + 3;
    }

    void addRow(String left, String right, {double? size, bool bold = false}) {
      final double fs = size ?? baseFs;
      final rightTp = TextPainter(
        text: TextSpan(
          text: right,
          style: _btTextStyle(fs, bold: bold),
        ),
        textDirection: TextDirection.ltr,
        textAlign: ui.TextAlign.right,
      )..layout(maxWidth: contentW * 0.45);

      final leftMaxW = (contentW - rightTp.width - 8).clamp(40.0, contentW);
      final leftTp = TextPainter(
        text: TextSpan(
          text: left,
          style: _btTextStyle(fs, bold: bold),
        ),
        textDirection: TextDirection.ltr,
        textAlign: ui.TextAlign.left,
      )..layout(maxWidth: leftMaxW);

      final double drawY = y;
      drawOps.add((c) {
        leftTp.paint(c, Offset(padX, drawY));
        rightTp.paint(c, Offset(widthPx - padX - rightTp.width, drawY));
      });
      y += (leftTp.height > rightTp.height ? leftTp.height : rightTp.height) + 4;
    }

    void addDivider() {
      y += 4;
      final double drawY = y;
      drawOps.add((c) {
        final p = Paint()
          ..color = const Color(0xFF000000)
          ..strokeWidth = 1.6;
        for (double x = padX; x < widthPx - padX; x += 10) {
          c.drawLine(Offset(x, drawY), Offset((x + 6).clamp(0, widthPx - padX), drawY), p);
        }
      });
      y += 8;
    }

    if (_printer.showStoreInfo) {
      addText(_printer.storeName, size: baseFs + headerDelta, bold: true, align: ui.TextAlign.center);
      if (_printer.storeAddress.isNotEmpty) {
        addText(_printer.storeAddress, size: (baseFs - 2).clamp(12.0, 34.0), align: ui.TextAlign.center);
      }
      if (_printer.storePhone.isNotEmpty) {
        addText('โทร: ${_printer.storePhone}', size: (baseFs - 2).clamp(12.0, 34.0), align: ui.TextAlign.center);
      }
      if (_printer.taxId.isNotEmpty) {
        addText('เลขผู้เสียภาษี: ${_printer.taxId}', size: (baseFs - 2).clamp(12.0, 34.0), align: ui.TextAlign.center);
      }
      addDivider();
    }

    if (_printer.showOrderId) addText('บิล: ${order.id}', bold: true);
    if (_printer.showDateTime) addText('วันที่: ${formatDateTime(order.createdAt)}', size: (baseFs - 2).clamp(12.0, 34.0));
    addText('ประเภท: ${order.orderTypeLabel}', size: (baseFs - 2).clamp(12.0, 34.0), bold: true);
    if (order.memberName.isNotEmpty) {
      addText('สมาชิก: ${order.memberName} (+${order.pointsEarned} แต้ม)', size: (baseFs - 2).clamp(12.0, 34.0));
    }
    addDivider();

    for (final it in order.items) {
      addRow('${it.name} x${it.qty}', formatBaht(it.price * it.qty));
      if (_printer.showToppings && it.toppings.isNotEmpty) {
        addText('  + ${it.toppings.join(', ')}', size: (baseFs - 2).clamp(12.0, 34.0));
      }
      if (_printer.showItemNote && it.note.isNotEmpty) {
        addText('  * ${it.note}', size: (baseFs - 2).clamp(12.0, 34.0));
      }
    }

    addDivider();
    addRow('รวม', formatBaht(order.subtotal));
    if (order.discount > 0) {
      addRow('ส่วนลด', '-${formatBaht(order.discount)}');
    }
    if (order.serviceCharge > 0) {
      addRow('ค่าบริการ', formatBaht(order.serviceCharge));
    }
    if (order.vatAmount > 0) {
      addRow('VAT', formatBaht(order.vatAmount));
    }
    addRow('ยอดสุทธิ', formatBaht(order.total), size: baseFs + (headerDelta * 0.65), bold: true);

    if (_printer.showPaymentDetail) {
      y += 3;
      addText(
        order.paymentMethod == 'cash' ? 'ชำระโดย: เงินสด' : 'ชำระโดย: พร้อมเพย์ / โอน',
        size: (baseFs - 1).clamp(12.0, 34.0),
      );
      if (order.paymentMethod == 'cash' && _printer.showCashChange) {
        addRow(
          'รับ ${formatBaht(order.cashReceived)}',
          'ทอน ${formatBaht(order.change)}',
          size: (baseFs - 1).clamp(12.0, 34.0),
        );
      }
    }

    if (_printer.showFooter && _printer.footerText.isNotEmpty) {
      addDivider();
      addText(_printer.footerText, size: (baseFs - 1).clamp(12.0, 34.0), align: ui.TextAlign.center);
    }

    y += 14;
    final int totalH = y.ceil();

    canvas.drawRect(
      Rect.fromLTWH(0, 0, widthPx.toDouble(), totalH.toDouble()),
      Paint()..color = const Color(0xFFFFFFFF),
    );
    for (final op in drawOps) {
      op(canvas);
    }

    final ui.Picture picture = recorder.endRecording();
    final ui.Image img = await picture.toImage(widthPx, totalH);
    final ByteData? byteData = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) {
      throw Exception('แปลงภาพใบเสร็จไม่สำเร็จ');
    }
    return (rgba: byteData.buffer.asUint8List(), widthPx: widthPx, heightPx: totalH);
  }

  Future<List<List<int>>> _renderReceiptToEscPosBands(SaleOrder order) async {
    final rendered = await _renderReceiptRgba(order);
    final rgba = rendered.rgba;
    final widthPx = rendered.widthPx;
    final totalH = rendered.heightPx;
    final int bytesPerRow = widthPx ~/ 8;
    final int threshold = _printer.btDarkness.clamp(100, 220);

    bool isBlack(int x, int yy) {
      if (yy >= totalH || x >= widthPx) return false;
      final int idx = (yy * widthPx + x) * 4;
      final int lum = ((rgba[idx] * 299) + (rgba[idx + 1] * 587) + (rgba[idx + 2] * 114)) ~/ 1000;
      return lum < threshold;
    }

    final List<List<int>> packets = [];
    final init = <int>[0x1B, 0x40, if (_printer.btCancelChineseMode) ...[0x1C, 0x2E]];
    if (_printer.openDrawer) {
      init.addAll([0x1B, 0x70, 0x00, 0x19, 0xFA]);
    }
    packets.add(init);

    final mode = _printer.btPrintMode;
    if (mode == 'raster_esc_star' || mode == 'raster_esc_star_24') {
      // ESC * 33 (24-dot double-density bit-image)
      packets.add([0x1B, 0x33, 24]);
      for (int yStart = 0; yStart < totalH; yStart += 24) {
        final slice = BytesBuilder();
        slice.add([
          0x1B, 0x2A, 33,
          widthPx & 0xFF, (widthPx >> 8) & 0xFF,
        ]);
        for (int x = 0; x < widthPx; x++) {
          for (int k = 0; k < 3; k++) {
            int b = 0;
            for (int bit = 0; bit < 8; bit++) {
              final int yy = yStart + k * 8 + bit;
              if (isBlack(x, yy)) b |= (1 << (7 - bit));
            }
            slice.addByte(b);
          }
        }
        slice.add([0x0D, 0x0A]);
        packets.add(slice.toBytes());
      }
      packets.add([0x1B, 0x32]);
    } else if (mode == 'raster_esc_star_8') {
      // ESC * 0 (8-dot single-density bit-image - most basic legacy command!)
      final int halfW = widthPx ~/ 2;
      packets.add([0x1B, 0x33, 16]);
      for (int yStart = 0; yStart < totalH; yStart += 8) {
        final slice = BytesBuilder();
        slice.add([
          0x1B, 0x2A, 0,
          halfW & 0xFF, (halfW >> 8) & 0xFF,
        ]);
        for (int x = 0; x < halfW; x++) {
          int b = 0;
          for (int bit = 0; bit < 8; bit++) {
            final int yy = yStart + bit;
            if (isBlack(x * 2, yy) || isBlack(x * 2 + 1, yy)) {
              b |= (1 << (7 - bit));
            }
          }
          slice.addByte(b);
        }
        slice.add([0x0D, 0x0A]);
        packets.add(slice.toBytes());
      }
      packets.add([0x1B, 0x32]);
    } else if (mode == 'bitmap_dither_gs_v0') {
      // Floyd-Steinberg error-diffusion dithered bitmap for crisp Thai edges
      final List<double> gray = List<double>.filled(widthPx * totalH, 255.0);
      for (int yy = 0; yy < totalH; yy++) {
        for (int x = 0; x < widthPx; x++) {
          final int idx = (yy * widthPx + x) * 4;
          gray[yy * widthPx + x] = (rgba[idx] * 0.299) + (rgba[idx + 1] * 0.587) + (rgba[idx + 2] * 0.114);
        }
      }
      final List<int> mono = List<int>.filled(widthPx * totalH, 0);
      for (int yy = 0; yy < totalH; yy++) {
        for (int x = 0; x < widthPx; x++) {
          final int p = yy * widthPx + x;
          final double oldVal = gray[p];
          final double newVal = oldVal < threshold ? 0.0 : 255.0;
          mono[p] = newVal == 0.0 ? 1 : 0;
          final double err = oldVal - newVal;
          if (x + 1 < widthPx) gray[p + 1] += err * 7.0 / 16.0;
          if (yy + 1 < totalH) {
            if (x > 0) gray[p + widthPx - 1] += err * 3.0 / 16.0;
            gray[p + widthPx] += err * 5.0 / 16.0;
            if (x + 1 < widthPx) gray[p + widthPx + 1] += err * 1.0 / 16.0;
          }
        }
      }
      final int bandHeight = _printer.btBandHeight.clamp(4, 24);
      for (int yStart = 0; yStart < totalH; yStart += bandHeight) {
        final int rows = (yStart + bandHeight <= totalH) ? bandHeight : (totalH - yStart);
        final band = BytesBuilder();
        band.add([
          0x1D, 0x76, 0x30, 0x00,
          bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF,
          rows & 0xFF, (rows >> 8) & 0xFF,
        ]);
        for (int dy = 0; dy < rows; dy++) {
          final int yy = yStart + dy;
          for (int bx = 0; bx < bytesPerRow; bx++) {
            int b = 0;
            for (int bit = 0; bit < 8; bit++) {
              if (mono[yy * widthPx + (bx * 8 + bit)] == 1) b |= (1 << (7 - bit));
            }
            band.addByte(b);
          }
        }
        packets.add(band.toBytes());
      }
    } else if (mode == 'bitmap_star_raster') {
      // Star Graphic Mode (Star SM-L200 / TSP143LAN style: ESC * r A, b n1 n2 data, ESC * r B)
      packets.add([0x1B, 0x2A, 0x72, 0x41]);
      for (int yy = 0; yy < totalH; yy++) {
        final row = BytesBuilder();
        row.add([0x62, bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF]);
        for (int bx = 0; bx < bytesPerRow; bx++) {
          int b = 0;
          for (int bit = 0; bit < 8; bit++) {
            if (isBlack(bx * 8 + bit, yy)) b |= (1 << (7 - bit));
          }
          row.addByte(b);
        }
        packets.add(row.toBytes());
      }
      packets.add([0x1B, 0x2A, 0x72, 0x42]);
    } else if (mode == 'bitmap_raw_gs_v0_full') {
      // Single full-frame GS v 0 header (chunked safely on send)
      final full = BytesBuilder();
      full.add([
        0x1D, 0x76, 0x30, 0x00,
        bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF,
        totalH & 0xFF, (totalH >> 8) & 0xFF,
      ]);
      for (int yy = 0; yy < totalH; yy++) {
        for (int bx = 0; bx < bytesPerRow; bx++) {
          int b = 0;
          for (int bit = 0; bit < 8; bit++) {
            if (isBlack(bx * 8 + bit, yy)) b |= (1 << (7 - bit));
          }
          full.addByte(b);
        }
      }
      packets.add(full.toBytes());
    } else {
      // GS v 0 raster (1-row ultra-safe mode OR configurable tiny bands)
      final int bandHeight = (mode == 'raster_gs_v0_1row') ? 1 : _printer.btBandHeight.clamp(4, 24);
      for (int yStart = 0; yStart < totalH; yStart += bandHeight) {
        final int rows = (yStart + bandHeight <= totalH) ? bandHeight : (totalH - yStart);
        final band = BytesBuilder();
        band.add([
          0x1D, 0x76, 0x30, 0x00,
          bytesPerRow & 0xFF, (bytesPerRow >> 8) & 0xFF,
          rows & 0xFF, (rows >> 8) & 0xFF,
        ]);
        for (int dy = 0; dy < rows; dy++) {
          final int yy = yStart + dy;
          for (int bx = 0; bx < bytesPerRow; bx++) {
            int b = 0;
            for (int bit = 0; bit < 8; bit++) {
              if (isBlack(bx * 8 + bit, yy)) b |= (1 << (7 - bit));
            }
            band.addByte(b);
          }
        }
        packets.add(band.toBytes());
      }
    }

    final feed = _printer.btFeedLines.clamp(1, 8);
    final tail = List<int>.filled(feed, 0x0A, growable: true);
    if (_printer.autoCut) {
      tail.addAll([0x1D, 0x56, 0x41, 0x03]);
    }
    packets.add(tail);
    return packets;
  }

  Future<void> _printThaiDiagnosticSlip() async {
    setState(() => _btBusy = true);
    try {
      if (_printer.connectionType == 'ble') {
        if (!_bleConnected || _bleWriteChar == null) {
          throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์ BLE');
        }
      } else {
        final hasPerm = await _ensureBluetoothPermission();
        if (!hasPerm) throw Exception('ยังไม่ได้รับสิทธิ์บลูทูธ');
        bool connected = await PrintBluetoothThermal.connectionStatus;
        if (!connected && _printer.bluetoothMac.isNotEmpty) {
          connected = await PrintBluetoothThermal.connect(macPrinterAddress: _printer.bluetoothMac);
          if (mounted) setState(() => _btConnected = connected);
        }
        if (!connected) throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์บลูทูธ');
      }

      final int cols = _effectiveCols();
      final packets = <List<int>>[];
      final init = <int>[0x1B, 0x40, if (_printer.btCancelChineseMode) ...[0x1C, 0x2E]];
      if (_printer.btCodePage >= 0) {
        init.addAll([0x1B, 0x74, _printer.btCodePage & 0xFF]);
      }
      packets.add(init);

      final bool useTis = _printer.receiptLanguage == 'bilingual' && _printer.btPrintMode != 'text_ascii';
      final bool is3Pass = useTis && _printer.btPrintMode == 'text_tis620_3pass';
      final String ruler = ('1234567890' * ((cols ~/ 10) + 1)).substring(0, cols);
      _addTextLine(packets, useTis ? '=== THAI & EN TEST ===' : '=== PRINTER COLUMN TEST ===', useTis620: useTis, bold: true, center: true);
      _addTextLine(packets, 'Paper: ${_printer.paperWidth}mm | Cols: $cols', useTis620: useTis);
      _addTextLine(packets, 'Mode: ${_btModeShortLabel(_printer.btPrintMode)} | Lang: ${_printer.receiptLanguage.toUpperCase()}', useTis620: useTis);
      _addTextLine(packets, 'CRLF: ${_printer.btUseCrLf ? "ON" : "OFF"} | FS.: ${_printer.btCancelChineseMode ? "ON" : "OFF"}', useTis620: useTis);
      _addTextLine(packets, ruler, useTis620: useTis);
      _addTextLine(packets, '=' * cols, useTis620: useTis);
      if (useTis) {
        _addTextLine(packets, 'ก ข ค ง จ ฉ ช ซ ณ ด ต', useTis620: true, threePass: is3Pass);
        _addTextLine(packets, 'กิ กี กึ กื กุ กู ก่ ก้ ก๊ ก๋', useTis620: true, threePass: is3Pass);
        _addTextLine(packets, 'ชาเย็น ไข่มุก ฿65 / Thai Tea', useTis620: true, threePass: is3Pass);
        _addTextLine(packets, 'ขอบคุณที่ใช้บริการครับ', useTis620: true, threePass: is3Pass);
      } else {
        _addTextLine(packets, '1x Americano (Iced)         65', useTis620: false);
        _addTextLine(packets, '2x Thai Tea + Boba         130', useTis620: false);
        _addTextLine(packets, 'Thank you for your visit!', useTis620: false, center: true);
      }

      final feed = _printer.btFeedLines.clamp(2, 8);
      final tail = List<int>.filled(feed, 0x0A, growable: true);
      if (_printer.autoCut) tail.addAll([0x1D, 0x56, 0x41, 0x03]);
      packets.add(tail);

      for (int i = 0; i < packets.length; i++) {
        await _writeBtBytesChunked(packets[i], label: 'Diag ${i + 1}/${packets.length}');
        await Future<void>.delayed(Duration(milliseconds: _printer.btBandDelayMs.clamp(10, 120)));
      }
      _toast('ส่งใบทดสอบภาษาไทยแล้ว!');
    } catch (e) {
      _toast('พิมพ์ใบทดสอบไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _btBusy = false);
    }
  }

  Future<void> _printGraphicCommandProbe() async {
    setState(() => _btBusy = true);
    try {
      if (_printer.connectionType == 'ble') {
        if (!_bleConnected || _bleWriteChar == null) {
          throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์ BLE');
        }
      } else {
        final hasPerm = await _ensureBluetoothPermission();
        if (!hasPerm) throw Exception('ยังไม่ได้รับสิทธิ์บลูทูธ');
        bool connected = await PrintBluetoothThermal.connectionStatus;
        if (!connected && _printer.bluetoothMac.isNotEmpty) {
          connected = await PrintBluetoothThermal.connect(macPrinterAddress: _printer.bluetoothMac);
          if (mounted) setState(() => _btConnected = connected);
        }
        if (!connected) throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์บลูทูธ');
      }

      final int barBytes = 32; // 256px wide black bar
      final nl = _nl();
      await _writeBtBytesChunked([0x1B, 0x40], label: 'Probe Init');
      await Future<void>.delayed(const Duration(milliseconds: 80));

      final results = <String>[];
      // Test 1: GS v 0 (256 x 8 black bar)
      try {
        final gsBar = BytesBuilder();
        gsBar.add(utf8.encode('1) GS v 0 BAR:$nl'));
        gsBar.add([0x1D, 0x76, 0x30, 0x00, barBytes & 0xFF, 0, 8, 0]);
        for (int i = 0; i < barBytes * 8; i++) {
          gsBar.addByte(0xFF);
        }
        gsBar.add([0x0A]);
        await _writeBtBytesChunked(gsBar.toBytes(), label: 'P1 GS v 0');
        results.add('1:OK');
      } catch (_) {
        results.add('1:FAIL');
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));

      // Test 2: ESC * 0 (8-dot single-density 128px black bar)
      try {
        final escBar = BytesBuilder();
        escBar.add(utf8.encode('2) ESC * 0 BAR:$nl'));
        escBar.add([0x1B, 0x33, 16, 0x1B, 0x2A, 0, 128, 0]);
        for (int i = 0; i < 128; i++) {
          escBar.addByte(0xFF);
        }
        escBar.add([0x0D, 0x0A, 0x1B, 0x32]);
        await _writeBtBytesChunked(escBar.toBytes(), label: 'P2 ESC *');
        results.add('2:OK');
      } catch (_) {
        results.add('2:FAIL');
      }
      await Future<void>.delayed(const Duration(milliseconds: 150));

      // Test 3: Star Graphic Mode (256 x 8 black bar)
      try {
        final star = BytesBuilder();
        star.add(utf8.encode('3) STAR GRAPHIC BAR:$nl'));
        star.add([0x1B, 0x2A, 0x72, 0x41]);
        for (int y = 0; y < 8; y++) {
          star.add([0x62, barBytes & 0xFF, 0]);
          for (int i = 0; i < barBytes; i++) {
            star.addByte(0xFF);
          }
        }
        star.add([0x1B, 0x2A, 0x72, 0x42, 0x0A, 0x0A, 0x0A]);
        await _writeBtBytesChunked(star.toBytes(), label: 'P3 Star');
        results.add('3:OK');
      } catch (_) {
        results.add('3:FAIL');
      }
      _toast('ผลส่งแถบดำ: ${results.join(" | ")} (ดูในกระดาษว่าข้อไหนออกเป็นแถบดำ)');
    } catch (e) {
      _toast('ทดสอบแถบดำไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _btBusy = false);
    }
  }

  Future<({Uint8List rgba, int widthPx, int heightPx})> _renderKitchenRgba(SaleOrder order) async {
    final int defaultWidth = _printer.paperWidth == 80 ? 576 : 384;
    final int widthPx = _printer.btCustomWidthPx > 0 ? _printer.btCustomWidthPx : defaultWidth;
    final double padX = _printer.btPaddingX.clamp(0, 24).toDouble();
    final double contentW = (widthPx - padX * 2).clamp(120, widthPx).toDouble();
    final double baseFs = (_printer.fontSize * 1.95).clamp(18, 34);
    final double headFs = baseFs + _printer.btHeaderSizeDelta.clamp(0, 14);
    final bool isEn = _printer.receiptLanguage == 'en';

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final white = Paint()..color = const Color(0xFFFFFFFF);
    double y = 10;

    void drawLine(String t, {double? fs, bool bold = false, TextAlign align = TextAlign.left}) {
      final tp = TextPainter(
        text: TextSpan(text: t, style: _btTextStyle(fs ?? baseFs, bold: bold)),
        textDirection: TextDirection.ltr,
        textAlign: align,
      )..layout(minWidth: contentW, maxWidth: contentW);
      tp.paint(canvas, Offset(padX, y));
      y += tp.height + 3;
    }

    void drawDivider({bool thick = false}) {
      y += 4;
      final p = Paint()
        ..color = const Color(0xFF000000)
        ..strokeWidth = thick ? 3.0 : 1.5;
      canvas.drawLine(Offset(padX, y), Offset(padX + contentW, y), p);
      y += thick ? 8 : 6;
    }

    final ops = <void Function()>[];
    void qLine(String t, {double? fs, bool bold = false, TextAlign align = TextAlign.left}) {
      ops.add(() => drawLine(t, fs: fs, bold: bold, align: align));
    }
    void qDiv({bool thick = false}) {
      ops.add(() => drawDivider(thick: thick));
    }

    qLine(isEn ? '*** KITCHEN ORDER ***' : '*** KITCHEN / ใบครัว ***', bold: true, align: TextAlign.center);
    qLine('Order: ${order.id}', fs: headFs, bold: true);
    qLine(formatDateTime(order.createdAt), fs: (baseFs - 3).clamp(14, 24));
    qLine(isEn ? _asciiOrderType(order) : '${_asciiOrderType(order)} (${order.orderTypeLabel})', bold: true);
    qDiv(thick: true);

    for (int idx = 0; idx < order.items.length; idx++) {
      final it = order.items[idx];
      final name = isEn ? _thaiToAscii(it.name, fallback: 'Item ${idx + 1}') : it.name;
      qLine('${it.qty}x $name', fs: baseFs + 2, bold: true);
      if (it.toppings.isNotEmpty) {
        final tops = isEn
            ? it.toppings.map((t) => _thaiToAscii(t)).where((t) => t.isNotEmpty && t != '-').join(', ')
            : it.toppings.join(', ');
        if (tops.isNotEmpty) qLine('   + $tops', fs: (baseFs - 2).clamp(14, 26));
      }
      if (it.note.isNotEmpty) {
        final nt = isEn ? _thaiToAscii(it.note) : it.note;
        if (nt.isNotEmpty && nt != '-') qLine('   * $nt', fs: (baseFs - 2).clamp(14, 26));
      }
    }
    qDiv();

    // First pass measure height using a tiny dummy canvas
    final dummyRec = ui.PictureRecorder();
    final dummyCanvas = Canvas(dummyRec);
    double calcY = 10;
    void mLine(String t, {double? fs, bool bold = false, TextAlign align = TextAlign.left}) {
      final tp = TextPainter(
        text: TextSpan(text: t, style: _btTextStyle(fs ?? baseFs, bold: bold)),
        textDirection: TextDirection.ltr,
        textAlign: align,
      )..layout(minWidth: contentW, maxWidth: contentW);
      tp.paint(dummyCanvas, Offset(padX, calcY));
      calcY += tp.height + 3;
    }
    mLine(isEn ? '*** KITCHEN ORDER ***' : '*** KITCHEN / ใบครัว ***', bold: true, align: TextAlign.center);
    mLine('Order: ${order.id}', fs: headFs, bold: true);
    mLine(formatDateTime(order.createdAt), fs: (baseFs - 3).clamp(14, 24));
    mLine(isEn ? _asciiOrderType(order) : '${_asciiOrderType(order)} (${order.orderTypeLabel})', bold: true);
    calcY += 12;
    for (int idx = 0; idx < order.items.length; idx++) {
      final it = order.items[idx];
      final name = isEn ? _thaiToAscii(it.name, fallback: 'Item ${idx + 1}') : it.name;
      mLine('${it.qty}x $name', fs: baseFs + 2, bold: true);
      if (it.toppings.isNotEmpty) {
        final tops = isEn
            ? it.toppings.map((t) => _thaiToAscii(t)).where((t) => t.isNotEmpty && t != '-').join(', ')
            : it.toppings.join(', ');
        if (tops.isNotEmpty) mLine('   + $tops', fs: (baseFs - 2).clamp(14, 26));
      }
      if (it.note.isNotEmpty) {
        final nt = isEn ? _thaiToAscii(it.note) : it.note;
        if (nt.isNotEmpty && nt != '-') mLine('   * $nt', fs: (baseFs - 2).clamp(14, 26));
      }
    }
    calcY += 20;
    dummyRec.endRecording().dispose();

    final int heightPx = calcY.ceil().clamp(64, 4000);
    canvas.drawRect(Rect.fromLTWH(0, 0, widthPx.toDouble(), heightPx.toDouble()), white);
    for (final fn in ops) {
      fn();
    }
    final picture = recorder.endRecording();
    final ui.Image img = await picture.toImage(widthPx, heightPx);
    final bd = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    picture.dispose();
    img.dispose();
    return (rgba: bd!.buffer.asUint8List(), widthPx: widthPx, heightPx: heightPx);
  }

  Future<List<List<int>>> _renderKitchenToEscPosBands(SaleOrder order) async {
    final rendered = await _renderKitchenRgba(order);
    final int widthPx = rendered.widthPx;
    final int heightPx = rendered.heightPx;
    final Uint8List rgba = rendered.rgba;
    final int widthBytes = (widthPx + 7) ~/ 8;
    final int threshold = _printer.btDarkness.clamp(100, 220);

    bool isBlack(int x, int y) {
      if (x >= widthPx || y >= heightPx) return false;
      final idx = (y * widthPx + x) * 4;
      final lum = 0.299 * rgba[idx] + 0.587 * rgba[idx + 1] + 0.114 * rgba[idx + 2];
      return lum < threshold;
    }

    final packets = <List<int>>[];
    packets.add([0x1B, 0x40, if (_printer.btCancelChineseMode) ...[0x1C, 0x2E]]);
    final int bandH = _printer.btBandHeight.clamp(8, 32);
    for (int y0 = 0; y0 < heightPx; y0 += bandH) {
      final int h = (y0 + bandH <= heightPx) ? bandH : (heightPx - y0);
      final band = BytesBuilder();
      band.add([0x1D, 0x76, 0x30, 0x00, widthBytes & 0xFF, (widthBytes >> 8) & 0xFF, h & 0xFF, (h >> 8) & 0xFF]);
      for (int y = y0; y < y0 + h; y++) {
        for (int xb = 0; xb < widthBytes; xb++) {
          int b = 0;
          for (int bit = 0; bit < 8; bit++) {
            if (isBlack(xb * 8 + bit, y)) b |= (0x80 >> bit);
          }
          band.addByte(b);
        }
      }
      packets.add(band.toBytes());
    }
    final feed = _printer.btFeedLines.clamp(2, 8);
    final tail = List<int>.filled(feed, 0x0A, growable: true);
    if (_printer.autoCut) tail.addAll([0x1D, 0x56, 0x41, 0x03]);
    packets.add(tail);
    return packets;
  }

  Future<void> _printKitchenTicket(SaleOrder order) async {
    setState(() => _printing = true);
    try {
      if (_printer.connectionType == 'ble') {
        if (!_bleConnected || _bleWriteChar == null) {
          throw Exception('กรุณาเชื่อมต่อเครื่องพิมพ์ BLE ก่อนพิมพ์ใบครัว');
        }
      } else {
        final hasPerm = await _ensureBluetoothPermission();
        if (!hasPerm) throw Exception('ยังไม่ได้รับสิทธิ์บลูทูธ');
        bool connected = await PrintBluetoothThermal.connectionStatus;
        if (!connected && _printer.bluetoothMac.isNotEmpty) {
          connected = await PrintBluetoothThermal.connect(macPrinterAddress: _printer.bluetoothMac);
          if (mounted) setState(() => _btConnected = connected);
        }
        if (!connected) {
          throw Exception('กรุณาเชื่อมต่อเครื่องพิมพ์บลูทูธก่อนพิมพ์ใบครัว');
        }
      }

      final bool isRasterMode = _printer.btPrintMode != 'text_ascii' &&
          _printer.btPrintMode != 'text_tis620' &&
          _printer.btPrintMode != 'text_tis620_3pass';
      if (isRasterMode) {
        final packets = await _renderKitchenToEscPosBands(order);
        final int bandDelay = _printer.btPrintSpeed >= 5 ? 0 : (_printer.btPrintSpeed == 4 ? 4 : _printer.btBandDelayMs.clamp(2, 120));
        for (int i = 0; i < packets.length; i++) {
          await _writeBtBytesChunked(packets[i], label: 'Kitchen ${i + 1}/${packets.length}');
          if (i + 1 < packets.length && bandDelay > 0) {
            await Future<void>.delayed(Duration(milliseconds: bandDelay));
          }
        }
        _toast('พิมพ์ใบครัว (${order.id}) แบบภาพคมชัดสำเร็จ!');
        return;
      }

      final int cols = _effectiveCols();
      final bool useTis = _printer.receiptLanguage == 'bilingual' && _printer.btPrintMode != 'text_ascii';
      final bool is3Pass = useTis && _printer.btPrintMode == 'text_tis620_3pass';
      final packets = <List<int>>[];
      final init = <int>[0x1B, 0x40, if (_printer.btCancelChineseMode) ...[0x1C, 0x2E]];
      if (useTis && _printer.btCodePage >= 0) {
        init.addAll([0x1B, 0x74, _printer.btCodePage & 0xFF]);
      }
      packets.add(init);

      _addTextLine(packets, useTis ? '*** KITCHEN / ใบครัว ***' : '*** KITCHEN ORDER ***',
          useTis620: useTis, threePass: is3Pass, bold: true, doubleSize: false, center: true);
      _addTextLine(packets, 'Order: ${order.id}',
          useTis620: useTis, bold: true, doubleSize: true);
      _addTextLine(packets, formatDateTime(order.createdAt), useTis620: useTis);
      _addTextLine(packets, useTis ? '${_asciiOrderType(order)} (${order.orderTypeLabel})' : _asciiOrderType(order),
          useTis620: useTis, threePass: is3Pass, bold: true);
      _addTextLine(packets, '=' * cols, useTis620: useTis);

      for (int idx = 0; idx < order.items.length; idx++) {
        final it = order.items[idx];
        final name = useTis ? it.name : _thaiToAscii(it.name, fallback: 'Item ${idx + 1}');
        _addTextLine(packets, '${it.qty}x $name',
            useTis620: useTis, threePass: is3Pass, bold: true);
        if (it.toppings.isNotEmpty) {
          final tops = useTis
              ? it.toppings.join(', ')
              : it.toppings.map((t) => _thaiToAscii(t)).where((t) => t.isNotEmpty && t != '-').join(', ');
          if (tops.isNotEmpty) {
            _addTextLine(packets, '   + $tops', useTis620: useTis, threePass: is3Pass);
          }
        }
        if (it.note.isNotEmpty) {
          final nt = useTis ? it.note : _thaiToAscii(it.note);
          if (nt.isNotEmpty && nt != '-') {
            _addTextLine(packets, '   * $nt', useTis620: useTis, threePass: is3Pass);
          }
        }
      }

      final feed = _printer.btFeedLines.clamp(2, 8);
      final tail = List<int>.filled(feed, 0x0A, growable: true);
      if (_printer.autoCut) tail.addAll([0x1D, 0x56, 0x41, 0x03]);
      packets.add(tail);

      for (int i = 0; i < packets.length; i++) {
        await _writeBtBytesChunked(packets[i], label: 'Kitchen ${i + 1}/${packets.length}');
        await Future<void>.delayed(Duration(milliseconds: _printer.btBandDelayMs.clamp(10, 120)));
      }
      _toast('พิมพ์ใบครัว (${order.id}) สำเร็จ!');
    } catch (e) {
      _toast('พิมพ์ใบครัวไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _printBluetoothEscPos(SaleOrder order) async {
    final hasPerm = await _ensureBluetoothPermission();
    if (!hasPerm) {
      throw Exception('ยังไม่ได้รับสิทธิ์บลูทูธ (อุปกรณ์ใกล้เคียง)');
    }
    bool connected = await PrintBluetoothThermal.connectionStatus;
    if (!connected && _printer.bluetoothMac.isNotEmpty) {
      connected = await PrintBluetoothThermal.connect(macPrinterAddress: _printer.bluetoothMac);
      if (mounted) setState(() => _btConnected = connected);
    }
    if (!connected) {
      throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์บลูทูธ กรุณาเลือกเครื่องพิมพ์ในแท็บ "พิมพ์"');
    }

    final List<List<int>> packets;
    if (_printer.btPrintMode == 'text_ascii') {
      packets = _buildTextReceiptPackets(order, useTis620: false, threePass: false);
    } else if (_printer.btPrintMode == 'text_tis620') {
      packets = _buildTextReceiptPackets(order, useTis620: _printer.receiptLanguage == 'bilingual', threePass: false);
    } else if (_printer.btPrintMode == 'text_tis620_3pass') {
      packets = _buildTextReceiptPackets(order, useTis620: _printer.receiptLanguage == 'bilingual', threePass: true);
    } else {
      packets = await _renderReceiptToEscPosBands(order);
    }

    final int bandDelay = _printer.btBandDelayMs.clamp(5, 300);
    for (int copy = 0; copy < _printer.copies.clamp(1, 5); copy++) {
      for (int i = 0; i < packets.length; i++) {
        await _writeBtBytesChunked(packets[i], label: 'แถบ ${i + 1}/${packets.length}');
        if (i + 1 < packets.length && bandDelay > 0) {
          await Future<void>.delayed(Duration(milliseconds: bandDelay));
        }
      }
      if (copy + 1 < _printer.copies.clamp(1, 5)) {
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<void> _printReceipt(SaleOrder order) async {
    setState(() => _printing = true);
    try {
      if (_printer.connectionType == 'ble') {
        if (!_bleConnected || _bleWriteChar == null) {
          throw Exception('ยังไม่ได้เชื่อมต่อเครื่องพิมพ์ BLE กรุณาสแกนและกดเชื่อมต่อในแท็บ "พิมพ์"');
        }
        final List<List<int>> packets;
        if (_printer.btPrintMode == 'text_ascii') {
          packets = _buildTextReceiptPackets(order, useTis620: false, threePass: false);
        } else if (_printer.btPrintMode == 'text_tis620') {
          packets = _buildTextReceiptPackets(order, useTis620: _printer.receiptLanguage == 'bilingual', threePass: false);
        } else if (_printer.btPrintMode == 'text_tis620_3pass') {
          packets = _buildTextReceiptPackets(order, useTis620: _printer.receiptLanguage == 'bilingual', threePass: true);
        } else {
          packets = await _renderReceiptToEscPosBands(order);
        }
        final int bandDelay = _printer.btPrintSpeed >= 5 ? 0 : (_printer.btPrintSpeed == 4 ? 4 : _printer.btBandDelayMs.clamp(2, 120));
        for (int copy = 0; copy < _printer.copies.clamp(1, 5); copy++) {
          for (int i = 0; i < packets.length; i++) {
            await _writeBleBytesChunked(packets[i], label: 'BLE ${i + 1}/${packets.length}');
            if (i + 1 < packets.length && bandDelay > 0) {
              await Future<void>.delayed(Duration(milliseconds: bandDelay));
            }
          }
          if (copy + 1 < _printer.copies.clamp(1, 5)) {
            await Future<void>.delayed(const Duration(milliseconds: 500));
          }
        }
        _toast('พิมพ์ผ่าน BLE สำเร็จ (${_printer.bluetoothName.isNotEmpty ? _printer.bluetoothName : 'BLE Printer'})');
      } else if (_printer.connectionType == 'bluetooth') {
        await _printBluetoothEscPos(order);
        _toast('พิมพ์ผ่านบลูทูธสำเร็จ (${_printer.bluetoothName.isNotEmpty ? _printer.bluetoothName : 'Printer'})');
      } else if (_printer.connectionType == 'network') {
        await _printNetworkEscPos(order);
        _toast('ส่งคำสั่งพิมพ์ไปยัง ${_printer.printerIp}:${_printer.printerPort} แล้ว');
      } else {
        await _printSystemPdf(order);
      }
    } catch (e) {
      _toast('พิมพ์ไม่สำเร็จ: $e');
    } finally {
      if (mounted) setState(() => _printing = false);
    }
  }

  Future<void> _printSystemPdf(SaleOrder order) async {
    final font = await PdfGoogleFonts.notoSansThaiRegular();
    final fontBold = await PdfGoogleFonts.notoSansThaiBold();
    final widthPt = (_printer.paperWidth == 80 ? 80 : 58) * PdfPageFormat.mm;
    final pageFormat = PdfPageFormat(widthPt, double.infinity, marginAll: 4 * PdfPageFormat.mm);

    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: pageFormat,
        build: (_) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            if (_printer.showStoreInfo) ...[
              pw.Text(_printer.storeName, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: fontBold, fontSize: _printer.fontSize + 3)),
              if (_printer.storeAddress.isNotEmpty)
                pw.Text(_printer.storeAddress, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
              if (_printer.storePhone.isNotEmpty)
                pw.Text('โทร: ${_printer.storePhone}', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
              if (_printer.taxId.isNotEmpty)
                pw.Text('เลขผู้เสียภาษี: ${_printer.taxId}', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
              pw.Divider(),
            ],
            if (_printer.showOrderId)
              pw.Text('บิล: ${order.id}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
            if (_printer.showDateTime)
              pw.Text('วันที่: ${formatDateTime(order.createdAt)}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
            pw.Divider(),
            ...order.items.map((it) => pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Row(
                      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                      children: [
                        pw.Expanded(child: pw.Text('${it.name} x${it.qty}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize))),
                        pw.Text(formatBaht(it.price * it.qty), style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
                      ],
                    ),
                    if (_printer.showToppings && it.toppings.isNotEmpty)
                      pw.Text(' + ${it.toppings.join(', ')}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
                    if (_printer.showItemNote && it.note.isNotEmpty)
                      pw.Text(' * ${it.note}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
                  ],
                )),
            pw.Divider(),
            if (order.discount > 0)
              pw.Row(
                mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                children: [
                  pw.Text('ส่วนลด', style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
                  pw.Text('-${formatBaht(order.discount)}', style: pw.TextStyle(font: font, fontSize: _printer.fontSize)),
                ],
              ),
            pw.Row(
              mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
              children: [
                pw.Text('ยอดสุทธิ', style: pw.TextStyle(font: fontBold, fontSize: _printer.fontSize + 2)),
                pw.Text(formatBaht(order.total), style: pw.TextStyle(font: fontBold, fontSize: _printer.fontSize + 2)),
              ],
            ),
            if (_printer.showPaymentDetail) ...[
              pw.SizedBox(height: 3),
              pw.Text(
                order.paymentMethod == 'cash' ? 'ชำระโดย: เงินสด' : 'ชำระโดย: พร้อมเพย์/โอน',
                style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1),
              ),
              if (order.paymentMethod == 'cash' && _printer.showCashChange)
                pw.Text(
                  'รับ ${formatBaht(order.cashReceived)} / ทอน ${formatBaht(order.change)}',
                  style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1),
                ),
            ],
            if (_printer.showFooter && _printer.footerText.isNotEmpty) ...[
              pw.Divider(),
              pw.Text(_printer.footerText, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: font, fontSize: _printer.fontSize - 1)),
            ],
          ],
        ),
      ),
    );

    final bytes = await doc.save();
    for (int i = 0; i < _printer.copies.clamp(1, 5); i++) {
      await Printing.layoutPdf(onLayout: (_) async => bytes);
    }
  }

  Future<void> _printNetworkEscPos(SaleOrder order) async {
    final socket = await Socket.connect(_printer.printerIp, _printer.printerPort, timeout: const Duration(seconds: 5));
    final lines = <String>[];
    if (_printer.showStoreInfo) {
      lines.add(_printer.storeName);
      if (_printer.storeAddress.isNotEmpty) lines.add(_printer.storeAddress);
      if (_printer.storePhone.isNotEmpty) lines.add('TEL: ${_printer.storePhone}');
      if (_printer.taxId.isNotEmpty) lines.add('TAX: ${_printer.taxId}');
      lines.add('--------------------------------');
    }
    if (_printer.showOrderId) lines.add('BILL: ${order.id}');
    if (_printer.showDateTime) lines.add('DATE: ${formatDateTime(order.createdAt)}');
    lines.add('--------------------------------');
    for (final it in order.items) {
      lines.add('${it.name} x${it.qty}   ${(it.price * it.qty).toStringAsFixed(2)}');
      if (_printer.showToppings && it.toppings.isNotEmpty) lines.add(' + ${it.toppings.join(', ')}');
      if (_printer.showItemNote && it.note.isNotEmpty) lines.add(' * ${it.note}');
    }
    lines.add('--------------------------------');
    if (order.discount > 0) lines.add('DISCOUNT: -${order.discount.toStringAsFixed(2)}');
    lines.add('TOTAL: ${order.total.toStringAsFixed(2)} THB');
    if (_printer.showPaymentDetail) {
      lines.add('PAY: ${order.paymentMethod == 'cash' ? 'CASH' : 'PROMPTPAY'}');
      if (order.paymentMethod == 'cash' && _printer.showCashChange) {
        lines.add('RCV: ${order.cashReceived.toStringAsFixed(2)} CHG: ${order.change.toStringAsFixed(2)}');
      }
    }
    if (_printer.showFooter && _printer.footerText.isNotEmpty) {
      lines.add('--------------------------------');
      lines.add(_printer.footerText);
    }
    lines.add('\n\n\n');

    final builder = BytesBuilder();
    for (int i = 0; i < _printer.copies.clamp(1, 5); i++) {
      builder.add([0x1B, 0x40]); // ESC @ init
      if (_printer.openDrawer && i == 0) {
        builder.add([0x1B, 0x70, 0x00, 0x19, 0xFA]); // Open cash drawer
      }
      builder.add(utf8.encode('${lines.join('\n')}\n'));
      if (_printer.autoCut) {
        builder.add([0x1D, 0x56, 0x41, 0x03]); // Cut paper
      }
    }
    socket.add(builder.toBytes());
    await socket.flush();
    await socket.close();
  }

  // ===== Product Add / Edit Form with Real Image Picker =====
  void _showProductForm({Product? existing}) {
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    final catCtrl = TextEditingController(text: existing?.category ?? 'เครื่องดื่ม');
    final priceCtrl = TextEditingController(text: existing != null ? existing.price.toStringAsFixed(0) : '');
    final costCtrl = TextEditingController(text: existing != null ? existing.cost.toStringAsFixed(0) : '');
    final stockCtrl = TextEditingController(text: existing != null ? existing.stock.toString() : '20');
    final emojiCtrl = TextEditingController(text: existing?.emoji ?? '☕');
    String imgBase64 = existing?.imageBase64 ?? '';
    bool isByWeight = existing?.isByWeight ?? false;
    String weightUnit = existing?.weightUnit ?? 'kg';

    showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          Future<void> pickImage(ImageSource source) async {
            try {
              final XFile? file = await _picker.pickImage(
                source: source,
                maxWidth: 600,
                maxHeight: 600,
                imageQuality: 72,
              );
              if (file == null) return;
              final bytes = await file.readAsBytes();
              setDialogState(() => imgBase64 = base64Encode(bytes));
            } catch (e) {
              _toast('เลือกรูปไม่สำเร็จ: $e');
            }
          }

          return AlertDialog(
            title: Text(existing == null ? 'เพิ่มสินค้าใหม่' : 'แก้ไขสินค้า'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      imgBase64.isNotEmpty
                          ? ClipRRect(
                              borderRadius: BorderRadius.circular(12),
                              child: Image.memory(base64Decode(imgBase64), width: 72, height: 72, fit: BoxFit.cover),
                            )
                          : _emojiBox(emojiCtrl.text.isEmpty ? '🛍️' : emojiCtrl.text, 72, 12),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            OutlinedButton.icon(
                              onPressed: () => pickImage(ImageSource.gallery),
                              icon: const Icon(Icons.photo_library_outlined, size: 18),
                              label: const Text('เลือกรูป', style: TextStyle(fontSize: 12)),
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () => pickImage(ImageSource.camera),
                                    child: const Icon(Icons.camera_alt_outlined, size: 18),
                                  ),
                                ),
                                if (imgBase64.isNotEmpty) ...[
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: OutlinedButton(
                                      onPressed: () => setDialogState(() => imgBase64 = ''),
                                      child: const Icon(Icons.delete_outline, color: Colors.red, size: 18),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'ชื่อสินค้า')),
                  TextField(controller: catCtrl, decoration: const InputDecoration(labelText: 'หมวดหมู่')),
                  SwitchListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: const Text('คิดราคาตามน้ำหนัก (ชั่งขาย)'),
                    value: isByWeight,
                    onChanged: (v) => setDialogState(() => isByWeight = v),
                  ),
                  if (isByWeight)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 6,
                        children: ['kg', 'ขีด', 'g'].map((u) {
                          return ChoiceChip(
                            visualDensity: VisualDensity.compact,
                            label: Text(u == 'kg' ? 'กก. (kg)' : (u == 'g' ? 'กรัม (g)' : 'ขีด (100g)')),
                            selected: weightUnit == u,
                            onSelected: (_) => setDialogState(() => weightUnit = u),
                          );
                        }).toList(),
                      ),
                    ),
                  TextField(
                    controller: priceCtrl,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: InputDecoration(
                      labelText: isByWeight ? 'ราคาขาย / $weightUnit (บาท)' : 'ราคาขาย (บาท)',
                    ),
                  ),
                  TextField(controller: costCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'ต้นทุน (บาท)')),
                  TextField(controller: stockCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'สต็อก')),
                  TextField(controller: emojiCtrl, decoration: const InputDecoration(labelText: 'Emoji สำรอง (กรณีไม่มีรูป)')),
                ],
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('ยกเลิก')),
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
                    imageBase64: imgBase64,
                    isByWeight: isByWeight,
                    weightUnit: weightUnit,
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
                  if (dialogCtx.mounted) Navigator.pop(dialogCtx);
                },
                child: const Text('บันทึก'),
              ),
            ],
          );
        },
      ),
    );
  }

  // ===== Toppings Manager =====
  void _showToppingsManager() {
    final nameCtrl = TextEditingController();
    final priceCtrl = TextEditingController();

    showDialog<void>(
      context: context,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('จัดการท็อปปิ้ง'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(controller: nameCtrl, decoration: const InputDecoration(hintText: 'ชื่อท็อปปิ้ง', isDense: true)),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextField(
                        controller: priceCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(hintText: 'ราคา', isDense: true),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.add_circle, color: Color(0xFF2563EB)),
                      onPressed: () async {
                        final name = nameCtrl.text.trim();
                        final price = double.tryParse(priceCtrl.text) ?? 0;
                        if (name.isEmpty) return;
                        setState(() {
                          _toppings.add(ToppingOption(
                            id: 't${DateTime.now().millisecondsSinceEpoch}',
                            name: name,
                            price: price,
                          ));
                        });
                        await _saveToppings();
                        nameCtrl.clear();
                        priceCtrl.clear();
                        setDialogState(() {});
                      },
                    ),
                  ],
                ),
                const Divider(),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 260),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: _toppings.length,
                    itemBuilder: (_, i) {
                      final t = _toppings[i];
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(t.name),
                        subtitle: Text('+${formatBaht(t.price)}'),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline, color: Colors.red),
                          onPressed: () async {
                            setState(() => _toppings.removeWhere((x) => x.id == t.id));
                            await _saveToppings();
                            setDialogState(() {});
                          },
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          actions: [
            FilledButton(onPressed: () => Navigator.pop(dialogCtx), child: const Text('ปิด')),
          ],
        ),
      ),
    );
  }

  // ===== Tabs =====
  Widget _buildPosTab() {
    final items = _filteredProducts;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: TextField(
            decoration: InputDecoration(
              hintText: 'ค้นหาสินค้า...',
              prefixIcon: const Icon(Icons.search),
              filled: true,
              fillColor: Colors.white,
              contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
            ),
            onChanged: (v) => setState(() => _searchQuery = v),
          ),
        ),
        SizedBox(
          height: 40,
          child: ListView(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            scrollDirection: Axis.horizontal,
            children: [
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: const Text('กลับบ้าน', style: TextStyle(fontSize: 12)),
                selected: _orderType == 'takeaway',
                onSelected: (_) => setState(() => _orderType = 'takeaway'),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: Text(_tableNo.isNotEmpty && _orderType == 'dine_in' ? 'โต๊ะ $_tableNo' : 'ทานที่ร้าน', style: const TextStyle(fontSize: 12)),
                selected: _orderType == 'dine_in',
                onSelected: (_) => _showTablePickerDialog(),
              ),
              const SizedBox(width: 6),
              ChoiceChip(
                visualDensity: VisualDensity.compact,
                label: const Text('เดลิเวอรี่', style: TextStyle(fontSize: 12)),
                selected: _orderType == 'delivery',
                onSelected: (_) => setState(() => _orderType = 'delivery'),
              ),
              const SizedBox(width: 8),
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.person_outline, size: 16),
                label: Text(_selectedMember != null ? '${_selectedMember!.name} (${_selectedMember!.points})' : 'สมาชิก', style: const TextStyle(fontSize: 12)),
                onPressed: () => _showMemberPickerDialog(forCheckout: true),
              ),
              const SizedBox(width: 6),
              ActionChip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.scale_outlined, size: 16, color: Color(0xFF2563EB)),
                label: const Text('ชั่งขายด่วน', style: TextStyle(fontSize: 12, color: Color(0xFF2563EB), fontWeight: FontWeight.w600)),
                onPressed: () => _showWeightDialog(),
              ),
            ],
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
              return ChoiceChip(
                label: Text(cat),
                selected: cat == _selectedCategory,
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
              childAspectRatio: 0.92,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
            ),
            itemCount: items.length,
            itemBuilder: (_, i) {
              final p = items[i];
              final inCart = _cart.where((c) => c.product.id == p.id).fold(0, (s, c) => s + c.qty);
              return InkWell(
                onTap: () => p.isByWeight ? _showWeightDialog(product: p) : _showProductCustomizeSheet(p),
                borderRadius: BorderRadius.circular(16),
                child: Ink(
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: inCart > 0 ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                      width: inCart > 0 ? 2 : 1,
                    ),
                  ),
                  child: Stack(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(
                            child: ClipRRect(
                              borderRadius: const BorderRadius.vertical(top: Radius.circular(15)),
                              child: p.imageBase64.isNotEmpty
                                  ? Image.memory(base64Decode(p.imageBase64), fit: BoxFit.cover)
                                  : Container(
                                      color: const Color(0xFFF1F5F9),
                                      alignment: Alignment.center,
                                      child: Text(p.emoji, style: const TextStyle(fontSize: 44)),
                                    ),
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text(
                                      p.isByWeight ? '${formatBaht(p.price)}/${p.weightUnit}' : formatBaht(p.price),
                                      style: const TextStyle(color: Color(0xFF2563EB), fontWeight: FontWeight.bold, fontSize: 14),
                                    ),
                                    Text('เหลือ ${p.stock}', style: const TextStyle(fontSize: 11, color: Colors.black45)),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      if (inCart > 0)
                        Positioned(
                          top: 8,
                          right: 8,
                          child: CircleAvatar(
                            radius: 13,
                            backgroundColor: const Color(0xFF2563EB),
                            child: Text('$inCart', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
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
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 92),
      children: [
        OutlinedButton.icon(
          onPressed: _showToppingsManager,
          icon: const Icon(Icons.layers_outlined),
          label: Text('จัดการท็อปปิ้ง (${_toppings.length} รายการ)'),
        ),
        const SizedBox(height: 10),
        ..._products.map((p) => Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: buildProductImage(p, size: 48, radius: 10),
                  title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('${p.category} • ทุน ${formatBaht(p.cost)} • สต็อก ${p.stock}'),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(formatBaht(p.price), style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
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
              ),
            )),
      ],
    );
  }

  Future<void> _voidOrderDialog(SaleOrder o) async {
    final reasonCtrl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('ยกเลิกบิล ${o.id}?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('ระบบจะคืนสต็อกสินค้า และหักแต้มสมาชิกกลับอัตโนมัติ (ไม่นับรวมยอดขาย)', style: TextStyle(fontSize: 12, color: Colors.black54)),
            const SizedBox(height: 8),
            TextField(controller: reasonCtrl, decoration: const InputDecoration(labelText: 'เหตุผล (ไม่บังคับ)', border: OutlineInputBorder(), isDense: true)),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('ไม่ใช่')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('ยืนยันยกเลิกบิล'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    setState(() {
      o.isVoided = true;
      o.voidReason = reasonCtrl.text.trim();
      for (final item in o.items) {
        final idx = _products.indexWhere((p) => p.name == item.name);
        if (idx >= 0) _products[idx].stock += item.qty;
      }
      if (o.memberPhone.isNotEmpty && o.pointsEarned > 0) {
        final mIdx = _members.indexWhere((m) => m.phone == o.memberPhone);
        if (mIdx >= 0) {
          _members[mIdx].points = (_members[mIdx].points - o.pointsEarned).clamp(0, 999999);
        }
      }
    });
    await _saveOrders();
    await _saveProducts();
    if (o.memberPhone.isNotEmpty && o.pointsEarned > 0) await _saveMembers();
    _toast('ยกเลิกบิล ${o.id} และคืนสต็อกเรียบร้อยแล้ว');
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
          color: o.isVoided ? const Color(0xFFFEF2F2) : null,
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: o.isVoided ? const Color(0xFFFEE2E2) : const Color(0xFFDBEAFE),
              child: Icon(
                o.isVoided ? Icons.cancel_outlined : (o.paymentMethod == 'cash' ? Icons.payments : Icons.qr_code),
                color: o.isVoided ? Colors.red : const Color(0xFF2563EB),
              ),
            ),
            title: Text(
              o.isVoided ? '${o.id} (ยกเลิกแล้ว)' : o.id,
              style: TextStyle(
                fontWeight: FontWeight.bold,
                decoration: o.isVoided ? TextDecoration.lineThrough : null,
              ),
            ),
            subtitle: Text('${formatDateTime(o.createdAt)} • ${o.items.length} รายการ • ${o.orderTypeLabel}'),
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  formatBaht(o.total),
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 15,
                    color: o.isVoided ? Colors.red : const Color(0xFF2563EB),
                    decoration: o.isVoided ? TextDecoration.lineThrough : null,
                  ),
                ),
                if (!o.isVoided)
                  IconButton(
                    tooltip: 'ยกเลิกบิล',
                    icon: const Icon(Icons.undo, color: Colors.red, size: 20),
                    onPressed: () => _voidOrderDialog(o),
                  ),
              ],
            ),
            onTap: () => _showReceiptPreviewDialog(o),
          ),
        );
      },
    );
  }

  Future<void> _showAddExpenseDialog() async {
    final titleCtrl = TextEditingController();
    final amountCtrl = TextEditingController();
    String category = 'วัตถุดิบ';
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          title: const Text('บันทึกรายจ่ายร้าน'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'รายการ เช่น ค่าน้ำแข็ง, ค่าเมล็ดกาแฟ')),
              const SizedBox(height: 8),
              TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'จำนวนเงิน (บาท)')),
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: category,
                decoration: const InputDecoration(labelText: 'หมวดหมู่'),
                items: ['วัตถุดิบ', 'น้ำ/ไฟ/เน็ต', 'ค่าแรง', 'บรรจุภัณฑ์', 'ทั่วไป']
                    .map((c) => DropdownMenuItem(value: c, child: Text(c)))
                    .toList(),
                onChanged: (v) => setDlg(() => category = v ?? 'วัตถุดิบ'),
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
            FilledButton(
              onPressed: () async {
                final t = titleCtrl.text.trim();
                final amt = double.tryParse(amountCtrl.text.trim()) ?? 0;
                if (t.isEmpty || amt <= 0) return;
                setState(() {
                  _expenses.insert(
                    0,
                    ExpenseRecord(
                      id: 'EXP-${DateTime.now().millisecondsSinceEpoch}',
                      title: t,
                      category: category,
                      amount: amt,
                      createdAt: DateTime.now(),
                    ),
                  );
                });
                await _saveExpenses();
                if (ctx.mounted) Navigator.pop(ctx);
                _toast('บันทึกรายจ่าย "$t" แล้ว');
              },
              child: const Text('บันทึก'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showMemberPickerDialog({bool forCheckout = false}) async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, MediaQuery.of(ctx).viewInsets.bottom + 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(forCheckout ? 'เลือกสมาชิกสะสมแต้ม' : 'จัดการสมาชิก / แต้มสะสม', style: const TextStyle(fontSize: 17, fontWeight: FontWeight.bold)),
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'ชื่อ', isDense: true, border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                Expanded(child: TextField(controller: phoneCtrl, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'เบอร์โทร', isDense: true, border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () async {
                    final n = nameCtrl.text.trim();
                    final p = phoneCtrl.text.trim();
                    if (n.isEmpty || p.isEmpty) return;
                    final m = MemberCustomer(id: 'M-${DateTime.now().millisecondsSinceEpoch}', name: n, phone: p);
                    setState(() {
                      _members.insert(0, m);
                      if (forCheckout) _selectedMember = m;
                    });
                    await _saveMembers();
                    nameCtrl.clear();
                    phoneCtrl.clear();
                    if (forCheckout && ctx.mounted) Navigator.pop(ctx);
                  },
                  child: const Text('เพิ่ม'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            if (_members.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text('ยังไม่มีสมาชิก', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)))
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 260),
                child: ListView.builder(
                  shrinkWrap: true,
                  itemCount: _members.length,
                  itemBuilder: (_, i) {
                    final m = _members[i];
                    return ListTile(
                      dense: true,
                      leading: const CircleAvatar(child: Icon(Icons.person, size: 18)),
                      title: Text(m.name),
                      subtitle: Text('${m.phone} • ${m.points} แต้ม'),
                      trailing: forCheckout
                          ? FilledButton(
                              onPressed: () {
                                setState(() => _selectedMember = m);
                                Navigator.pop(ctx);
                              },
                              child: const Text('เลือก'),
                            )
                          : IconButton(
                              icon: const Icon(Icons.delete_outline, color: Colors.red),
                              onPressed: () async {
                                setState(() => _members.removeAt(i));
                                await _saveMembers();
                                if (ctx.mounted) Navigator.pop(ctx);
                              },
                            ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _showTablePickerDialog() async {
    final customCtrl = TextEditingController(text: _tableNo);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('เลือกเลขโต๊ะ (ทานที่ร้าน)'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: List.generate(12, (i) {
                final t = 'T${i + 1}';
                return ChoiceChip(
                  label: Text(t),
                  selected: _tableNo == t,
                  onSelected: (_) {
                    setState(() {
                      _orderType = 'dine_in';
                      _tableNo = t;
                    });
                    Navigator.pop(ctx);
                  },
                );
              }),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: customCtrl,
              decoration: const InputDecoration(labelText: 'หรือพิมพ์เลขโต๊ะเอง', isDense: true, border: OutlineInputBorder()),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
          FilledButton(
            onPressed: () {
              setState(() {
                _orderType = 'dine_in';
                _tableNo = customCtrl.text.trim();
              });
              Navigator.pop(ctx);
            },
            child: const Text('ตกลง'),
          ),
        ],
      ),
    );
  }

  Future<void> _promptAdminUnlock() async {
    final pinCtrl = TextEditingController();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('ใส่รหัส PIN เจ้าของร้าน'),
        content: TextField(
          controller: pinCtrl,
          obscureText: true,
          keyboardType: TextInputType.number,
          maxLength: 6,
          decoration: const InputDecoration(labelText: 'PIN (ค่าเริ่มต้น 1234)', border: OutlineInputBorder()),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('ยกเลิก')),
          FilledButton(
            onPressed: () async {
              if (pinCtrl.text.trim() == _shop.adminPin) {
                setState(() => _shop.isCashierMode = false);
                await _saveShop();
                if (ctx.mounted) Navigator.pop(ctx);
                _toast('ปลดล็อกโหมดเจ้าของร้านแล้ว');
              } else {
                _toast('รหัส PIN ไม่ถูกต้อง');
              }
            },
            child: const Text('ปลดล็อก'),
          ),
        ],
      ),
    );
  }

  Widget _buildDashboardTab() {
    if (_isLockedCashier) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.lock_outline, size: 56, color: Colors.black38),
              const SizedBox(height: 12),
              const Text('อยู่ในโหมดพนักงานขาย', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              const Text('กรุณาใส่รหัส PIN เจ้าของร้านเพื่อดูยอดกำไรและตั้งค่าร้าน', textAlign: TextAlign.center, style: TextStyle(color: Colors.black54)),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _promptAdminUnlock, icon: const Icon(Icons.lock_open), label: const Text('ปลดล็อกด้วย PIN')),
            ],
          ),
        ),
      );
    }

    final filteredOrders = _orders.where((o) => !o.isVoided && _isInSelectedRange(o.createdAt)).toList();
    // 7-day sales bar chart data
    final nowDay = DateTime.now();
    final List<({String label, double total})> last7Days = [];
    double max7 = 1.0;
    for (int d = 6; d >= 0; d--) {
      final target = DateTime(nowDay.year, nowDay.month, nowDay.day).subtract(Duration(days: d));
      final sum = _orders
          .where((o) => !o.isVoided && o.createdAt.year == target.year && o.createdAt.month == target.month && o.createdAt.day == target.day)
          .fold(0.0, (s, o) => s + o.total);
      if (sum > max7) max7 = sum;
      last7Days.add((label: '${target.day}/${target.month}', total: sum));
    }
    // Top 5 best-selling items from filteredOrders
    final Map<String, ({int qty, double rev})> itemStats = {};
    for (final o in filteredOrders) {
      for (final it in o.items) {
        final prev = itemStats[it.name] ?? (qty: 0, rev: 0.0);
        itemStats[it.name] = (qty: prev.qty + it.qty, rev: prev.rev + (it.price * it.qty));
      }
    }
    final top5 = itemStats.entries.toList()..sort((a, b) => b.value.qty.compareTo(a.value.qty));
    final top5List = top5.take(5).toList();
    final filteredExpenses = _expenses.where((e) => _isInSelectedRange(e.createdAt)).toList();
    final totalRevenue = filteredOrders.fold(0.0, (s, o) => s + o.total);
    final totalCost = filteredOrders.fold(0.0, (s, o) => s + o.totalCost);
    final totalExpenses = filteredExpenses.fold(0.0, (s, e) => s + e.amount);
    final grossProfit = totalRevenue - totalCost;
    final netProfit = grossProfit - totalExpenses;
    final cashTotal = filteredOrders.where((o) => o.paymentMethod == 'cash').fold(0.0, (s, o) => s + o.total);
    final qrTotal = filteredOrders.where((o) => o.paymentMethod == 'promptpay').fold(0.0, (s, o) => s + o.total);
    final lowStockProducts = _products.where((p) => p.stock <= 5).toList();

    Widget statCard(String title, String value, IconData icon, Color color) {
      return Card(
        margin: EdgeInsets.zero,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(icon, color: color),
              const SizedBox(height: 6),
              Text(title, style: const TextStyle(color: Colors.black54, fontSize: 12)),
              const SizedBox(height: 4),
              Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Wrap(
          spacing: 6,
          children: [('today', 'วันนี้'), ('7d', '7 วัน'), ('month', 'เดือนนี้'), ('all', 'ทั้งหมด')]
              .map((e) => ChoiceChip(
                    visualDensity: VisualDensity.compact,
                    label: Text(e.$2),
                    selected: _reportRange == e.$1,
                    onSelected: (_) => setState(() => _reportRange = e.$1),
                  ))
              .toList(),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.35,
          children: [
            statCard('ยอดขายรวม', formatBaht(totalRevenue), Icons.attach_money, const Color(0xFF2563EB)),
            statCard('กำไรสุทธิจริง', formatBaht(netProfit), Icons.trending_up, netProfit >= 0 ? const Color(0xFF7C3AED) : Colors.red),
            statCard('รายจ่ายร้าน', formatBaht(totalExpenses), Icons.money_off, const Color(0xFFDC2626)),
            statCard('จำนวนบิล', '${filteredOrders.length} บิล', Icons.receipt_long, const Color(0xFF2563EB)),
          ],
        ),
        if (lowStockProducts.isNotEmpty) ...[
          const SizedBox(height: 12),
          Card(
            color: const Color(0xFFFFF7ED),
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.warning_amber_rounded, color: Color(0xFFEA580C)),
                      const SizedBox(width: 6),
                      Text('สินค้าใกล้หมด (${lowStockProducts.length} รายการ)', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF9A3412))),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ...lowStockProducts.map((p) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${p.emoji} ${p.name}'),
                        subtitle: Text('คงเหลือ ${p.stock} ชิ้น'),
                        trailing: TextButton(
                          onPressed: () async {
                            setState(() => p.stock += 10);
                            await _saveProducts();
                            _toast('เติมสต็อก ${p.name} +10 แล้ว');
                          },
                          child: const Text('+10'),
                        ),
                      )),
                ],
              ),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('กราฟยอดขาย 7 วันล่าสุด', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 12),
                SizedBox(
                  height: 118,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: last7Days.map((day) {
                      final ratio = (day.total / max7).clamp(0.04, 1.0);
                      return Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            Text(
                              day.total > 0 ? day.total.toStringAsFixed(0) : '',
                              style: const TextStyle(fontSize: 9, color: Colors.black54),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 2),
                            Container(
                              height: 76 * ratio,
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              decoration: BoxDecoration(
                                color: day.total > 0 ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(day.label, style: const TextStyle(fontSize: 10, color: Colors.black54)),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (top5List.isNotEmpty) ...[
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('เมนูขายดี 5 อันดับแรก', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                  const SizedBox(height: 6),
                  ...top5List.asMap().entries.map((entry) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        leading: CircleAvatar(
                          radius: 13,
                          backgroundColor: const Color(0xFFDBEAFE),
                          child: Text('${entry.key + 1}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
                        ),
                        title: Text(entry.value.key),
                        subtitle: Text('ขายได้ ${entry.value.value.qty} ชิ้น'),
                        trailing: Text(formatBaht(entry.value.value.rev), style: const TextStyle(fontWeight: FontWeight.bold)),
                      )),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
        ],
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('ยอดแยกตามช่องทางชำระเงิน', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 10),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('เงินสด'), Text(formatBaht(cashTotal), style: const TextStyle(fontWeight: FontWeight.bold))]),
                const SizedBox(height: 4),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('โอน / พร้อมเพย์'), Text(formatBaht(qrTotal), style: const TextStyle(fontWeight: FontWeight.bold))]),
                const Divider(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [const Text('กำไรเบื้องต้น (ก่อนหักรายจ่าย)'), Text(formatBaht(grossProfit), style: const TextStyle(fontWeight: FontWeight.w600))]),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('รายรับ–รายจ่ายร้าน', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    FilledButton.icon(
                      style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
                      onPressed: _showAddExpenseDialog,
                      icon: const Icon(Icons.add, size: 16),
                      label: const Text('บันทึกรายจ่าย'),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                if (_expenses.isEmpty)
                  const Text('ยังไม่มีรายการรายจ่าย', style: TextStyle(color: Colors.black54, fontSize: 13))
                else
                  ..._expenses.take(8).map((e) => ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(e.title),
                        subtitle: Text('${e.category} • ${formatDateTime(e.createdAt)}'),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('-${formatBaht(e.amount)}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
                            IconButton(
                              icon: const Icon(Icons.close, size: 16),
                              onPressed: () async {
                                setState(() => _expenses.removeWhere((x) => x.id == e.id));
                                await _saveExpenses();
                              },
                            ),
                          ],
                        ),
                      )),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: const Icon(Icons.people_outline, color: Color(0xFF2563EB)),
            title: Text('สมาชิก & แต้มสะสม (${_members.length} คน)'),
            subtitle: Text('อัตรา: ${_shop.bahtPerPoint} บาท = 1 แต้ม'),
            trailing: TextButton(onPressed: () => _showMemberPickerDialog(forCheckout: false), child: const Text('จัดการ')),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: ExpansionTile(
            leading: const Icon(Icons.settings_outlined, color: Color(0xFF2563EB)),
            title: const Text('ตั้งค่าภาษี (VAT), ค่าบริการ & สิทธิ์พนักงาน'),
            children: [
              SwitchListTile(
                dense: true,
                title: Text('คิดค่าบริการ (Service Charge ${_shop.serviceChargePercent.toStringAsFixed(0)}%)'),
                value: _shop.serviceChargeEnabled,
                onChanged: (v) async {
                  setState(() => _shop.serviceChargeEnabled = v);
                  await _saveShop();
                },
              ),
              if (_shop.serviceChargeEnabled)
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Slider(
                    min: 0,
                    max: 20,
                    divisions: 20,
                    label: '${_shop.serviceChargePercent.round()}%',
                    value: _shop.serviceChargePercent.clamp(0, 20),
                    onChanged: (v) async {
                      setState(() => _shop.serviceChargePercent = v);
                      await _saveShop();
                    },
                  ),
                ),
              SwitchListTile(
                dense: true,
                title: Text('คิดภาษีมูลค่าเพิ่ม (VAT ${_shop.vatPercent.toStringAsFixed(0)}%)'),
                value: _shop.vatEnabled,
                onChanged: (v) async {
                  setState(() => _shop.vatEnabled = v);
                  await _saveShop();
                },
              ),
              if (_shop.vatEnabled)
                SwitchListTile(
                  dense: true,
                  title: const Text('ราคารวม VAT แล้ว (VAT Included)'),
                  value: _shop.vatIncluded,
                  onChanged: (v) async {
                    setState(() => _shop.vatIncluded = v);
                    await _saveShop();
                  },
                ),
              const Divider(height: 1),
              SwitchListTile(
                dense: true,
                title: const Text('เปิดล็อกสิทธิ์พนักงานด้วย PIN'),
                subtitle: Text('PIN เจ้าของร้าน: ${_shop.adminPin}'),
                value: _shop.roleLockEnabled,
                onChanged: (v) async {
                  setState(() {
                    _shop.roleLockEnabled = v;
                    if (!v) _shop.isCashierMode = false;
                  });
                  await _saveShop();
                },
              ),
              if (_shop.roleLockEnabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                  child: OutlinedButton.icon(
                    onPressed: _showChangeAdminPinDialog,
                    icon: const Icon(Icons.pin_outlined),
                    label: const Text('เปลี่ยนรหัส PIN เจ้าของร้าน'),
                  ),
                ),
              if (_shop.roleLockEnabled)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: FilledButton.icon(
                    onPressed: () async {
                      setState(() => _shop.isCashierMode = true);
                      await _saveShop();
                      _toast('สลับเข้าโหมดพนักงานขายแล้ว');
                    },
                    icon: const Icon(Icons.lock),
                    label: const Text('สลับเข้าโหมดพนักงานขายตอนนี้'),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      _keepScreenOn ? Icons.wb_sunny_outlined : Icons.bedtime_outlined,
                      color: const Color(0xFF2563EB),
                      size: 20,
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'หน้าจอไม่หลับ & พักแสงประหยัดพลังงาน',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: _fcmReady ? const Color(0xFFDBEAFE) : const Color(0xFFF1F5F9),
                        borderRadius: BorderRadius.circular(99),
                      ),
                      child: Text(
                        _fcmReady ? 'FCM Push ON' : 'Local Alert',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w600,
                          color: _fcmReady ? const Color(0xFF2563EB) : Colors.black54,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('เปิดหน้าจอค้างไว้ (ไม่ให้จอดับ)'),
                  subtitle: const Text('เหมาะสำหรับเครื่องวางหน้าเคาน์เตอร์ขายตลอดวัน'),
                  value: _keepScreenOn,
                  onChanged: (v) {
                    setState(() => _keepScreenOn = v);
                    _saveScreenPowerPrefs();
                  },
                ),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('พักแสงหน้าจออัตโนมัติ (ประหยัดไฟ)'),
                  subtitle: const Text('หรี่แสงลงเมื่อไม่ได้แตะจอ — แตะที่ใดก็สว่างทันที'),
                  value: _autoDimEnabled,
                  onChanged: (v) {
                    setState(() {
                      _autoDimEnabled = v;
                      if (!v) _isDimmed = false;
                    });
                    _saveScreenPowerPrefs();
                  },
                ),
                if (_autoDimEnabled) ...[
                  const SizedBox(height: 4),
                  const Text('พักแสงเมื่อไม่แตะจอ:', style: TextStyle(fontSize: 12, color: Colors.black54)),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [15, 30, 60, 120, 180].map((sec) {
                      final label = sec < 60 ? '$sec วิ' : '${sec ~/ 60} นาที';
                      return ChoiceChip(
                        label: Text(label),
                        selected: _autoDimSeconds == sec,
                        onSelected: (_) {
                          setState(() => _autoDimSeconds = sec);
                          _saveScreenPowerPrefs();
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text('ระดับความมืด: ${(_autoDimLevel * 100).round()}%', style: const TextStyle(fontSize: 12)),
                      Expanded(
                        child: Slider(
                          min: 0.30,
                          max: 0.85,
                          divisions: 11,
                          value: _autoDimLevel.clamp(0.30, 0.85),
                          onChanged: (v) {
                            setState(() => _autoDimLevel = v);
                            _saveScreenPowerPrefs();
                          },
                        ),
                      ),
                    ],
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        setState(() => _isDimmed = true);
                        _toast('พักแสงหน้าจอแล้ว — แตะตรงไหนก็ได้เพื่อสว่างทันที');
                      },
                      icon: const Icon(Icons.brightness_low, size: 18),
                      label: const Text('พักแสงตอนนี้ (ทดสอบ)'),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('สำรองข้อมูล, ส่งออก & แจ้งเตือน', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _exportBackupJson,
                      icon: const Icon(Icons.backup_outlined, size: 18),
                      label: const Text('สำรอง JSON'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _showRestoreBackupDialog,
                      icon: const Icon(Icons.restore, size: 18),
                      label: const Text('กู้คืน JSON'),
                    ),
                    OutlinedButton.icon(
                      onPressed: _exportSalesCsv,
                      icon: const Icon(Icons.table_chart_outlined, size: 18),
                      label: const Text('ส่งออก CSV'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () => _showLocalNotification(
                        'ทดสอบแจ้งเตือน ThaiPOS',
                        'ระบบแจ้งเตือนบนหน้าจอมือถือพร้อมใช้งานแล้วครับ!',
                        id: 9999,
                      ),
                      icon: const Icon(Icons.notifications_active_outlined, size: 18),
                      label: const Text('ทดสอบแจ้งเตือน'),
                    ),
                  ],
                ),
                const Divider(height: 20),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('แจ้งเตือนสรุปยอดปิดร้านประจำวัน', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  subtitle: Text('เตือนเวลา ${_dailyClosingHour.toString().padLeft(2, '0')}:00 น. + เช็กอัปเดตเบื้องหลังทุก 6 ชม.'),
                  value: _dailyClosingEnabled,
                  onChanged: (v) async {
                    setState(() => _dailyClosingEnabled = v);
                    final prefs = await SharedPreferences.getInstance();
                    await prefs.setBool('daily_closing_enabled', v);
                  },
                ),
                if (_dailyClosingEnabled)
                  Wrap(
                    spacing: 6,
                    children: [18, 20, 21, 22, 23]
                        .map((h) => ChoiceChip(
                              visualDensity: VisualDensity.compact,
                              label: Text('$h:00', style: const TextStyle(fontSize: 11)),
                              selected: _dailyClosingHour == h,
                              onSelected: (_) async {
                                setState(() => _dailyClosingHour = h);
                                final prefs = await SharedPreferences.getInstance();
                                await prefs.setInt('daily_closing_hour', h);
                              },
                            ))
                        .toList(),
                  ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.asset('assets/icon/app_icon_rounded_1024.png', width: 40, height: 40, fit: BoxFit.cover),
            ),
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

  Widget _buildPrinterSettingsTab() {
    void update(VoidCallback fn) {
      setState(fn);
      _savePrinter();
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 24),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('การเชื่อมต่อเครื่องพิมพ์', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 10),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'ble', label: Text('BLE', style: TextStyle(fontSize: 12)), icon: Icon(Icons.bluetooth_searching, size: 18)),
                    ButtonSegment(value: 'bluetooth', label: Text('BT', style: TextStyle(fontSize: 12)), icon: Icon(Icons.bluetooth, size: 18)),
                    ButtonSegment(value: 'network', label: Text('Wi-Fi', style: TextStyle(fontSize: 12)), icon: Icon(Icons.wifi, size: 18)),
                    ButtonSegment(value: 'system', label: Text('PDF', style: TextStyle(fontSize: 12)), icon: Icon(Icons.print, size: 18)),
                  ],
                  selected: {_printer.connectionType},
                  onSelectionChanged: (s) => update(() => _printer.connectionType = s.first),
                ),
                if (_printer.connectionType == 'ble') ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _bleConnected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _bleConnected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _bleConnected ? Icons.bluetooth_connected : Icons.bluetooth_searching,
                              color: _bleConnected ? const Color(0xFF2563EB) : Colors.black45,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _bleConnected
                                        ? 'เชื่อมต่อ BLE แล้ว: ${_printer.bluetoothName}'
                                        : 'Bluetooth LE (แบบเดียวกับ Google Chrome)',
                                    style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                                  ),
                                  Text(
                                    _bleConnected
                                        ? 'MTU: $_bleMtu • UUID: ${_bleWriteUuid.length > 8 ? _bleWriteUuid.substring(0, 8) : _bleWriteUuid}...'
                                        : 'เหมาะกับเครื่องพิมพ์ภาพ Raster Image (GS v 0) 58mm/80mm',
                                    style: const TextStyle(fontSize: 11, color: Colors.black54),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            Expanded(
                              child: FilledButton.icon(
                                onPressed: _bleBusy ? null : _scanBlePrinters,
                                icon: _bleBusy
                                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                                    : const Icon(Icons.search, size: 18),
                                label: Text(_bleBusy ? 'กำลังสแกน...' : 'สแกนเครื่องพิมพ์ BLE'),
                              ),
                            ),
                            if (_bleConnected) ...[
                              const SizedBox(width: 8),
                              OutlinedButton(
                                onPressed: _bleBusy ? null : _disconnectBlePrinter,
                                child: const Text('ตัดการเชื่อมต่อ'),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              label: const Text('ภาพ GS v 0 เร็ว (แบบ Chrome)'),
                              onPressed: () => update(() {
                                _printer.btPrintMode = 'raster_gs_v0';
                                _printer.btCancelChineseMode = false;
                                _printer.btBandHeight = 24;
                                _printer.btPrintSpeed = 5;
                                _printer.btChunkSize = 240;
                                _printer.btChunkDelayMs = 2;
                                _printer.btBandDelayMs = 0;
                                _printer.btRetryCount = 2;
                              }),
                            ),
                            ActionChip(
                              label: const Text('58mm (384px)'),
                              onPressed: () => update(() {
                                _printer.paperWidth = 58;
                                _printer.btCustomWidthPx = 384;
                              }),
                            ),
                            ActionChip(
                              label: const Text('80mm (576px)'),
                              onPressed: () => update(() {
                                _printer.paperWidth = 80;
                                _printer.btCustomWidthPx = 576;
                              }),
                            ),
                          ],
                        ),
                        if (_bleConnected) ...[
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: _bleBusy ? null : _printGraphicCommandProbe,
                            icon: const Icon(Icons.graphic_eq),
                            label: const Text('ทดสอบแถบดำ 3 คำสั่งผ่าน BLE'),
                          ),
                        ],
                        if (_bleDevices.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          ..._bleDevices.map((sr) {
                            final adv = sr.advertisementData.advName;
                            final pname = sr.device.platformName;
                            final name = pname.isNotEmpty ? pname : (adv.isNotEmpty ? adv : 'BLE Device');
                            final isSelected = _bleConnected && _bleDevice?.remoteId == sr.device.remoteId;
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                Icons.print,
                                color: isSelected ? const Color(0xFF2563EB) : Colors.black54,
                              ),
                              title: Text(name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text('${sr.device.remoteId.str} • RSSI ${sr.rssi}', style: const TextStyle(fontSize: 11)),
                              trailing: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: isSelected ? const Color(0xFF2563EB) : null,
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: _bleBusy ? null : () => _connectBlePrinter(sr.device, name),
                                child: Text(isSelected ? 'เชื่อมแล้ว' : 'เชื่อมต่อ'),
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ],
                if (_printer.connectionType == 'bluetooth') ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _btConnected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _btConnected ? const Color(0xFF2563EB) : const Color(0xFFE2E8F0)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Icon(
                              _btConnected ? Icons.bluetooth_connected : Icons.bluetooth_disabled,
                              color: _btConnected ? const Color(0xFF2563EB) : Colors.black45,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                _btConnected
                                    ? 'เชื่อมต่อแล้ว: ${_printer.bluetoothName}'
                                    : (_printer.bluetoothName.isNotEmpty
                                        ? 'จำค่าไว้: ${_printer.bluetoothName} (ยังไม่เชื่อมต่อ)'
                                        : 'ยังไม่ได้เชื่อมต่อเครื่องพิมพ์บลูทูธ'),
                                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                              ),
                            ),
                            if (_btConnected)
                              TextButton(
                                onPressed: _btBusy ? null : _disconnectBtPrinter,
                                child: const Text('ตัดต่อ', style: TextStyle(color: Colors.red)),
                              ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        OutlinedButton.icon(
                          onPressed: _btBusy ? null : _loadPairedBtPrinters,
                          icon: _btBusy
                              ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                              : const Icon(Icons.search),
                          label: const Text('ค้นหาเครื่องพิมพ์ที่จับคู่ไว้ (Paired)'),
                        ),
                        if (_btConnected) ...[
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: _btBusy
                                ? null
                                : () async {
                                    setState(() => _btBusy = true);
                                    try {
                                      final testBytes = <int>[
                                        0x1B, 0x40,
                                        ...utf8.encode('=== THAIPOS BLUETOOTH TEST ===\nOK! PRINTER CONNECTED\n\n\n\n'),
                                      ];
                                      final ok = await PrintBluetoothThermal.writeBytes(testBytes);
                                      _toast(ok ? 'ส่งข้อความทดสอบสำเร็จ!' : 'ส่งข้อความทดสอบไม่สำเร็จ');
                                    } catch (e) {
                                      _toast('ทดสอบพิมพ์ผิดพลาด: $e');
                                    } finally {
                                      if (mounted) setState(() => _btBusy = false);
                                    }
                                  },
                            icon: const Icon(Icons.text_fields),
                            label: const Text('ทดสอบพิมพ์ข้อความเร็ว (เช็กการรับข้อมูล)'),
                          ),
                        ],
                        if (_btDevices.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          ..._btDevices.map((d) {
                            final isSelected = _printer.bluetoothMac == d.macAdress && _btConnected;
                            return ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              leading: Icon(
                                Icons.print,
                                color: isSelected ? const Color(0xFF2563EB) : Colors.black54,
                              ),
                              title: Text(d.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                              subtitle: Text(d.macAdress, style: const TextStyle(fontSize: 11)),
                              trailing: FilledButton(
                                style: FilledButton.styleFrom(
                                  backgroundColor: isSelected ? const Color(0xFF2563EB) : null,
                                  visualDensity: VisualDensity.compact,
                                ),
                                onPressed: _btBusy ? null : () => _connectBtPrinter(d),
                                child: Text(isSelected ? 'เชื่อมแล้ว' : 'เชื่อมต่อ'),
                              ),
                            );
                          }),
                        ],
                        const SizedBox(height: 10),
                        const Divider(height: 1),
                        const SizedBox(height: 10),
                        const Text('ภาษาใบเสร็จ (ป้องกันสระลอย)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              label: const Text('อังกฤษทั้งหมด (ไว/คม/ชัวร์สุด)'),
                              selected: _printer.receiptLanguage == 'en',
                              onSelected: (_) => update(() {
                                _printer.receiptLanguage = 'en';
                                if (_printer.btPrintMode == 'text_tis620' || _printer.btPrintMode == 'text_tis620_3pass') {
                                  _printer.btPrintMode = 'text_ascii';
                                }
                              }),
                            ),
                            ChoiceChip(
                              label: const Text('2 ภาษา (EN + ไทย)'),
                              selected: _printer.receiptLanguage == 'bilingual',
                              onSelected: (_) => update(() {
                                _printer.receiptLanguage = 'bilingual';
                                if (_printer.btPrintMode == 'text_ascii') {
                                  _printer.btPrintMode = 'text_tis620_3pass';
                                }
                              }),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        const Text('โหมดการพิมพ์บลูทูธ (ลองสลับให้เข้ากับเครื่อง)', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ChoiceChip(
                              label: const Text('TIS-620 (1-Pass)'),
                              selected: _printer.btPrintMode == 'text_tis620',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'text_tis620'),
                            ),
                            ChoiceChip(
                              label: const Text('TIS-620 (3-Pass แก้สระลอย)'),
                              selected: _printer.btPrintMode == 'text_tis620_3pass',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'text_tis620_3pass'),
                            ),
                            ChoiceChip(
                              label: const Text('อังกฤษ ASCII'),
                              selected: _printer.btPrintMode == 'text_ascii',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'text_ascii'),
                            ),
                            ChoiceChip(
                              label: const Text('ภาพ GS v 0'),
                              selected: _printer.btPrintMode == 'raster_gs_v0',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'raster_gs_v0'),
                            ),
                            ChoiceChip(
                              label: const Text('ภาพ GS v 0 (1px)'),
                              selected: _printer.btPrintMode == 'raster_gs_v0_1row',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'raster_gs_v0_1row'),
                            ),
                            ChoiceChip(
                              label: const Text('ภาพ ESC * (24-dot)'),
                              selected: _printer.btPrintMode == 'raster_esc_star' || _printer.btPrintMode == 'raster_esc_star_24',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'raster_esc_star_24'),
                            ),
                            ChoiceChip(
                              label: const Text('ภาพ ESC * (8-dot)'),
                              selected: _printer.btPrintMode == 'raster_esc_star_8',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'raster_esc_star_8'),
                            ),
                            ChoiceChip(
                              label: const Text('Bitmap เต็มใบ (Full GS v 0)'),
                              selected: _printer.btPrintMode == 'bitmap_raw_gs_v0_full',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'bitmap_raw_gs_v0_full'),
                            ),
                            ChoiceChip(
                              label: const Text('Bitmap ไล่เฉด (Dither)'),
                              selected: _printer.btPrintMode == 'bitmap_dither_gs_v0',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'bitmap_dither_gs_v0'),
                            ),
                            ChoiceChip(
                              label: const Text('Star Graphic (SM-L200)'),
                              selected: _printer.btPrintMode == 'bitmap_star_raster',
                              onSelected: (_) => update(() => _printer.btPrintMode = 'bitmap_star_raster'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        const Text('สูตรตั้งค่าด่วน', style: TextStyle(fontSize: 12, color: Colors.black54)),
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            ActionChip(
                              label: const Text('อังกฤษ 58/80mm (แนะนำ)'),
                              onPressed: () => update(() {
                                _printer.receiptLanguage = 'en';
                                _printer.btPrintMode = 'text_ascii';
                                _printer.btUseCrLf = true;
                                _printer.btBoldHeaderTotal = true;
                                _printer.btCancelChineseMode = true;
                                _printer.btCharsPerLine = 0;
                                _printer.btChunkSize = 128;
                                _printer.btChunkDelayMs = 15;
                                _printer.btBandDelayMs = 20;
                                _printer.btRetryCount = 2;
                              }),
                            ),
                            ActionChip(
                              label: const Text('2 ภาษา (ไทย+EN)'),
                              onPressed: () => update(() {
                                _printer.receiptLanguage = 'bilingual';
                                _printer.btPrintMode = 'text_tis620';
                                _printer.btCodePage = 21;
                                _printer.btUseCrLf = true;
                                _printer.btBoldHeaderTotal = true;
                                _printer.btChunkSize = 128;
                                _printer.btChunkDelayMs = 15;
                                _printer.btBandDelayMs = 25;
                                _printer.btRetryCount = 2;
                              }),
                            ),
                            ActionChip(
                              label: const Text('ไทย 3-Pass'),
                              onPressed: () => update(() {
                                _printer.receiptLanguage = 'bilingual';
                                _printer.btPrintMode = 'text_tis620_3pass';
                                _printer.btCodePage = 21;
                                _printer.btUseCrLf = true;
                                _printer.btChunkSize = 128;
                                _printer.btChunkDelayMs = 15;
                                _printer.btBandDelayMs = 25;
                              }),
                            ),
                            ActionChip(
                              label: const Text('ภาพทีละ 1px (ชัวร์สุด)'),
                              onPressed: () => update(() {
                                _printer.btPrintMode = 'raster_gs_v0_1row';
                                _printer.btChunkSize = 64;
                                _printer.btChunkDelayMs = 25;
                                _printer.btBandDelayMs = 15;
                                _printer.btRetryCount = 3;
                              }),
                            ),
                            ActionChip(
                              label: const Text('ภาพ 8-dot เก่าสุด'),
                              onPressed: () => update(() {
                                _printer.btPrintMode = 'raster_esc_star_8';
                                _printer.btChunkSize = 64;
                                _printer.btChunkDelayMs = 35;
                                _printer.btBandDelayMs = 60;
                                _printer.btRetryCount = 3;
                              }),
                            ),
                          ],
                        ),
                        if (_btConnected) ...[
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: _btBusy ? null : _printThaiDiagnosticSlip,
                            icon: const Icon(Icons.fact_check_outlined),
                            label: const Text('พิมพ์ใบทดสอบคอลัมน์ 58/80mm & ภาษา'),
                          ),
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: _btBusy ? null : _printGraphicCommandProbe,
                            icon: const Icon(Icons.graphic_eq),
                            label: const Text('ทดสอบแถบดำ 3 คำสั่ง (GS v 0 / ESC * / Star)'),
                          ),
                        ],
                        const SizedBox(height: 6),
                        ExpansionTile(
                          tilePadding: EdgeInsets.zero,
                          title: const Text('ตั้งค่าภาษาไทย, แบบอักษร, ความไว & ภาพ Bitmap/Raster', style: TextStyle(fontSize: 13)),
                          children: [
                            Row(
                              children: [
                                Text('ความไวในการพิมพ์: ระดับ ${_printer.btPrintSpeed}/5', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                                Expanded(
                                  child: Slider(
                                    min: 1,
                                    max: 5,
                                    divisions: 4,
                                    value: _printer.btPrintSpeed.toDouble().clamp(1, 5),
                                    onChanged: (v) => update(() {
                                      final sp = v.round();
                                      _printer.btPrintSpeed = sp;
                                      if (sp == 1) {
                                        _printer.btChunkSize = 64;
                                        _printer.btChunkDelayMs = 60;
                                        _printer.btBandDelayMs = 100;
                                        _printer.btRetryCount = 3;
                                      } else if (sp == 2) {
                                        _printer.btChunkSize = 64;
                                        _printer.btChunkDelayMs = 35;
                                        _printer.btBandDelayMs = 60;
                                        _printer.btRetryCount = 3;
                                      } else if (sp == 3) {
                                        _printer.btChunkSize = 128;
                                        _printer.btChunkDelayMs = 25;
                                        _printer.btBandDelayMs = 45;
                                        _printer.btRetryCount = 2;
                                      } else if (sp == 4) {
                                        _printer.btChunkSize = 256;
                                        _printer.btChunkDelayMs = 15;
                                        _printer.btBandDelayMs = 25;
                                        _printer.btRetryCount = 2;
                                      } else {
                                        _printer.btChunkSize = 512;
                                        _printer.btChunkDelayMs = 10;
                                        _printer.btBandDelayMs = 15;
                                        _printer.btRetryCount = 1;
                                      }
                                    }),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('แบบอักษรไทย (ภาพ): ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [('sans', 'ปกติ'), ('bold', 'หนาทั้งบิล'), ('serif', 'มีหัว'), ('mono', 'เท่ากัน')]
                                        .map((e) => ChoiceChip(
                                              label: Text(e.$2, style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btFontStyle == e.$1,
                                              onSelected: (_) => update(() => _printer.btFontStyle = e.$1),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text('ขนาดหัวบิลเพิ่ม: +${_printer.btHeaderSizeDelta.round()} px', style: const TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Slider(
                                    min: 0,
                                    max: 14,
                                    divisions: 14,
                                    value: _printer.btHeaderSizeDelta.clamp(0, 14),
                                    onChanged: (v) => update(() => _printer.btHeaderSizeDelta = v),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text('ระยะห่างบรรทัด: ${_printer.btLineHeight.toStringAsFixed(2)}', style: const TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Slider(
                                    min: 1.0,
                                    max: 1.8,
                                    divisions: 8,
                                    value: _printer.btLineHeight.clamp(1.0, 1.8),
                                    onChanged: (v) => update(() => _printer.btLineHeight = v),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text('ขอบซ้าย-ขวา: ${_printer.btPaddingX.round()} px', style: const TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Slider(
                                    min: 0,
                                    max: 24,
                                    divisions: 12,
                                    value: _printer.btPaddingX.clamp(0, 24),
                                    onChanged: (v) => update(() => _printer.btPaddingX = v),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('กว้างภาพ (px): ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [(0, 'Auto'), (320, '320'), (360, '360'), (384, '384'), (408, '408'), (512, '512'), (576, '576')]
                                        .map((e) => ChoiceChip(
                                              label: Text(e.$2, style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btCustomWidthPx == e.$1,
                                              onSelected: (_) => update(() => _printer.btCustomWidthPx = e.$1),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('Code Page ไทย: ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [(-1, 'ข้าม'), (21, '21'), (26, '26'), (255, '255')]
                                        .map((e) => ChoiceChip(
                                              label: Text(e.$2, style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btCodePage == e.$1,
                                              onSelected: (_) => update(() => _printer.btCodePage = e.$1),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('ตัวอักษร/บรรทัด: ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [(0, 'Auto'), (24, '24'), (30, '30'), (32, '32'), (42, '42'), (48, '48')]
                                        .map((e) => ChoiceChip(
                                              label: Text(e.$2, style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btCharsPerLine == e.$1,
                                              onSelected: (_) => update(() => _printer.btCharsPerLine = e.$1),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text('ยกเลิกโหมดจีนอัตโนมัติ (FS . แก้เครื่องพิมพ์ไม่รับภาพ/ไทย)', style: TextStyle(fontSize: 12)),
                              value: _printer.btCancelChineseMode,
                              onChanged: (v) => update(() => _printer.btCancelChineseMode = v),
                            ),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text('ขึ้นบรรทัดใหม่แบบ CRLF (\\r\\n)', style: TextStyle(fontSize: 12)),
                              value: _printer.btUseCrLf,
                              onChanged: (v) => update(() => _printer.btUseCrLf = v),
                            ),
                            SwitchListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: const Text('หัวบิลและยอดสุทธิตัวใหญ่หนา (โหมดข้อความ)', style: TextStyle(fontSize: 12)),
                              value: _printer.btBoldHeaderTotal,
                              onChanged: (v) => update(() => _printer.btBoldHeaderTotal = v),
                            ),
                            if (_printer.btPrintMode == 'raster_gs_v0')
                              Row(
                                children: [
                                  const Text('สูงต่อแถบ: ', style: TextStyle(fontSize: 12)),
                                  Expanded(
                                    child: Wrap(
                                      spacing: 4,
                                      children: [4, 8, 12, 16, 24]
                                          .map((v) => ChoiceChip(
                                                label: Text('${v}px', style: const TextStyle(fontSize: 11)),
                                                visualDensity: VisualDensity.compact,
                                                selected: _printer.btBandHeight == v,
                                                onSelected: (_) => update(() => _printer.btBandHeight = v),
                                              ))
                                          .toList(),
                                    ),
                                  ),
                                ],
                              ),
                            Row(
                              children: [
                                const Text('ส่งครั้งละ: ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [64, 128, 256, 512]
                                        .map((v) => ChoiceChip(
                                              label: Text('${v}B', style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btChunkSize == v,
                                              onSelected: (_) => update(() => _printer.btChunkSize = v),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text('หน่วงระหว่างชุด: ${_printer.btChunkDelayMs} ms', style: const TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Slider(
                                    min: 10,
                                    max: 100,
                                    divisions: 9,
                                    value: _printer.btChunkDelayMs.toDouble().clamp(10, 100),
                                    onChanged: (v) => update(() => _printer.btChunkDelayMs = v.round()),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                Text('หน่วงระหว่างแถบ: ${_printer.btBandDelayMs} ms', style: const TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Slider(
                                    min: 10,
                                    max: 160,
                                    divisions: 15,
                                    value: _printer.btBandDelayMs.toDouble().clamp(10, 160),
                                    onChanged: (v) => update(() => _printer.btBandDelayMs = v.round()),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('ความเข้มหมึก: ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [(135, 'อ่อน'), (165, 'ปกติ'), (195, 'เข้ม')]
                                        .map((e) => ChoiceChip(
                                              label: Text(e.$2, style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btDarkness == e.$1,
                                              onSelected: (_) => update(() => _printer.btDarkness = e.$1),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('ลองซ้ำเมื่อสะดุด: ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [0, 1, 2, 3]
                                        .map((v) => ChoiceChip(
                                              label: Text('$v ครั้ง', style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btRetryCount == v,
                                              onSelected: (_) => update(() => _printer.btRetryCount = v),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                            Row(
                              children: [
                                const Text('เลื่อนกระดาษท้ายบิล: ', style: TextStyle(fontSize: 12)),
                                Expanded(
                                  child: Wrap(
                                    spacing: 4,
                                    children: [2, 3, 4, 6]
                                        .map((v) => ChoiceChip(
                                              label: Text('$v บรรทัด', style: const TextStyle(fontSize: 11)),
                                              visualDensity: VisualDensity.compact,
                                              selected: _printer.btFeedLines == v,
                                              onSelected: (_) => update(() => _printer.btFeedLines = v),
                                            ))
                                        .toList(),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ],
                if (_printer.connectionType == 'network') ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        flex: 3,
                        child: TextFormField(
                          initialValue: _printer.printerIp,
                          decoration: const InputDecoration(labelText: 'IP เครื่องพิมพ์', border: OutlineInputBorder(), isDense: true),
                          onChanged: (v) => update(() => _printer.printerIp = v.trim()),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextFormField(
                          initialValue: '${_printer.printerPort}',
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(labelText: 'Port', border: OutlineInputBorder(), isDense: true),
                          onChanged: (v) => update(() => _printer.printerPort = int.tryParse(v) ?? 9100),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    const Text('ขนาดกระดาษ: '),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('58mm'),
                      selected: _printer.paperWidth == 58,
                      onSelected: (_) => update(() => _printer.paperWidth = 58),
                    ),
                    const SizedBox(width: 8),
                    ChoiceChip(
                      label: const Text('80mm'),
                      selected: _printer.paperWidth == 80,
                      onSelected: (_) => update(() => _printer.paperWidth = 80),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Text('ขนาดตัวอักษร: ${_printer.fontSize.toInt()} pt'),
                    Expanded(
                      child: Slider(
                        min: 8,
                        max: 16,
                        divisions: 8,
                        value: _printer.fontSize.clamp(8, 16),
                        onChanged: (v) => update(() => _printer.fontSize = v),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Text('จำนวนสำเนา'),
                    Row(
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline),
                          onPressed: _printer.copies > 1 ? () => update(() => _printer.copies--) : null,
                        ),
                        Text('${_printer.copies}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline),
                          onPressed: _printer.copies < 5 ? () => update(() => _printer.copies++) : null,
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('ข้อมูลหัวบิลและท้ายบิล', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: _printer.storeName,
                  decoration: const InputDecoration(labelText: 'ชื่อร้าน', isDense: true),
                  onChanged: (v) => update(() => _printer.storeName = v),
                ),
                TextFormField(
                  initialValue: _printer.storeAddress,
                  decoration: const InputDecoration(labelText: 'ที่อยู่ร้าน', isDense: true),
                  onChanged: (v) => update(() => _printer.storeAddress = v),
                ),
                TextFormField(
                  initialValue: _printer.storePhone,
                  decoration: const InputDecoration(labelText: 'เบอร์โทร', isDense: true),
                  onChanged: (v) => update(() => _printer.storePhone = v),
                ),
                TextFormField(
                  initialValue: _printer.taxId,
                  decoration: const InputDecoration(labelText: 'เลขผู้เสียภาษี', isDense: true),
                  onChanged: (v) => update(() => _printer.taxId = v),
                ),
                TextFormField(
                  initialValue: _printer.footerText,
                  decoration: const InputDecoration(labelText: 'ข้อความท้ายบิล', isDense: true),
                  onChanged: (v) => update(() => _printer.footerText = v),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              SwitchListTile(title: const Text('แสดงข้อมูลร้านหัวบิล'), value: _printer.showStoreInfo, onChanged: (v) => update(() => _printer.showStoreInfo = v)),
              SwitchListTile(title: const Text('แสดงเลขที่บิล'), value: _printer.showOrderId, onChanged: (v) => update(() => _printer.showOrderId = v)),
              SwitchListTile(title: const Text('แสดงวันที่และเวลา'), value: _printer.showDateTime, onChanged: (v) => update(() => _printer.showDateTime = v)),
              SwitchListTile(title: const Text('แสดงท็อปปิ้งในใบเสร็จ'), value: _printer.showToppings, onChanged: (v) => update(() => _printer.showToppings = v)),
              SwitchListTile(title: const Text('แสดงหมายเหตุเมนู'), value: _printer.showItemNote, onChanged: (v) => update(() => _printer.showItemNote = v)),
              SwitchListTile(title: const Text('แสดงวิธีชำระเงิน'), value: _printer.showPaymentDetail, onChanged: (v) => update(() => _printer.showPaymentDetail = v)),
              SwitchListTile(title: const Text('แสดงเงินรับและเงินทอน'), value: _printer.showCashChange, onChanged: (v) => update(() => _printer.showCashChange = v)),
              SwitchListTile(title: const Text('แสดงข้อความท้ายบิล'), value: _printer.showFooter, onChanged: (v) => update(() => _printer.showFooter = v)),
              SwitchListTile(title: const Text('ตัดกระดาษอัตโนมัติ (ESC/POS)'), value: _printer.autoCut, onChanged: (v) => update(() => _printer.autoCut = v)),
              SwitchListTile(title: const Text('เด้งลิ้นชักเก็บเงินอัตโนมัติ (ESC/POS)'), value: _printer.openDrawer, onChanged: (v) => update(() => _printer.openDrawer = v)),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _showReceiptPreviewDialog(_sampleOrder()),
                icon: const Icon(Icons.visibility_outlined),
                label: const Text('พรีวิวใบเสร็จ'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: const Color(0xFF2563EB)),
                onPressed: _printing ? null : () => _printReceipt(_sampleOrder()),
                icon: const Icon(Icons.print),
                label: const Text('ทดสอบพิมพ์'),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _printing ? null : () => _printKitchenTicket(_sampleOrder()),
                icon: const Icon(Icons.restaurant_outlined),
                label: const Text('ทดสอบใบครัว'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _printing ? null : () => _printSystemPdf(_sampleOrder()),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('พิมพ์ผ่านระบบ/RawBT'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final titles = ['ขายหน้าร้าน (POS)', 'จัดการสินค้า & ท็อปปิ้ง', 'ประวัติบิล', 'สรุปยอดขาย', 'ตั้งค่าเครื่องพิมพ์'];
    final pages = [
      _buildPosTab(),
      _buildProductsTab(),
      _buildOrdersTab(),
      _buildDashboardTab(),
      _buildPrinterSettingsTab(),
    ];

    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _resetIdleDimTimer(),
      onPointerMove: (_) => _resetIdleDimTimer(),
      child: Stack(
        children: [
          Scaffold(
      appBar: AppBar(
        title: Text(titles[_selectedTab]),
        actions: [
          IconButton(
            tooltip: _keepScreenOn ? 'หน้าจอไม่หลับ: เปิด (แตะเพื่อสลับ)' : 'หน้าจอไม่หลับ: ปิด (แตะเพื่อเปิด)',
            onPressed: () {
              setState(() => _keepScreenOn = !_keepScreenOn);
              _saveScreenPowerPrefs();
              _toast(_keepScreenOn ? 'เปิดโหมดหน้าจอไม่หลับแล้ว' : 'ปิดโหมดหน้าจอไม่หลับแล้ว');
            },
            icon: Icon(_keepScreenOn ? Icons.wb_sunny : Icons.bedtime_outlined),
          ),
          IconButton(
            tooltip: 'พักแสงหน้าจอตอนนี้',
            onPressed: () {
              setState(() => _isDimmed = true);
            },
            icon: const Icon(Icons.brightness_low_outlined),
          ),
          IconButton(
            tooltip: 'เช็กอัปเดตแอป',
            onPressed: _checkingUpdate ? null : () => _checkForUpdate(silent: false),
            icon: _checkingUpdate
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : const Icon(Icons.system_update_outlined),
          ),
        ],
      ),
      body: _loading ? const Center(child: CircularProgressIndicator()) : pages[_selectedTab],
      floatingActionButton: _selectedTab == 0 && _cartCount > 0
          ? FloatingActionButton.extended(
              backgroundColor: const Color(0xFF2563EB),
              foregroundColor: Colors.white,
              onPressed: _openCashierSheet,
              icon: const Icon(Icons.calculate_outlined),
              label: Text('คิดเงิน ($_cartCount) • ${formatBaht(_cartTotal)}'),
            )
          : _selectedTab == 1
              ? FloatingActionButton.extended(
                  backgroundColor: const Color(0xFF2563EB),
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
          NavigationDestination(icon: Icon(Icons.point_of_sale), label: 'ขาย'),
          NavigationDestination(icon: Icon(Icons.inventory_2_outlined), label: 'สินค้า'),
          NavigationDestination(icon: Icon(Icons.receipt_long_outlined), label: 'ประวัติ'),
          NavigationDestination(icon: Icon(Icons.bar_chart_outlined), label: 'สรุปยอด'),
          NavigationDestination(icon: Icon(Icons.print_outlined), label: 'พิมพ์'),
        ],
      ),
          ),
          Positioned.fill(
            child: IgnorePointer(
              ignoring: true,
              child: AnimatedOpacity(
                opacity: _isDimmed ? _autoDimLevel.clamp(0.30, 0.85) : 0.0,
                duration: const Duration(milliseconds: 350),
                child: const ColoredBox(color: Colors.black),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
