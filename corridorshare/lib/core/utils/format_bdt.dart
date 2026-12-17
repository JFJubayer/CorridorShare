import 'package:intl/intl.dart';

final _bdt = NumberFormat('#,##0.##', 'en');

String formatBdt(num amount) => '৳${_bdt.format(amount)}';
