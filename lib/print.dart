library print;

export 'package:mostbyte_print/enums/cyrillic_encoding.dart';
export 'package:mostbyte_print/enums/printer_profile.dart';

import 'dart:ffi';
import 'dart:typed_data';

import 'package:charset_converter/charset_converter.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter_esc_pos_network/flutter_esc_pos_network.dart';
import 'package:mostbyte_print/enums/connection_type.dart';
import 'package:mostbyte_print/enums/cyrillic_encoding.dart';
import 'package:mostbyte_print/enums/printer_profile.dart';
import 'package:mostbyte_print/esc_pos/esc_pos_utils_plus.dart';
import 'package:intl/intl.dart';
import 'package:image/image.dart';
import 'package:win32/win32.dart';

import './models/data_models/data_models.dart';

class MostbytePrint {
  static const List<int> _escReset = [0x1B, 0x40];

  ConnectionType connectionType;
  PaperSize paperSize;
  String ip;
  String name;
  CapabilityProfile? profile;
  String profileName;
  CyrillicEncoding cyrillicEncoding;

  MostbytePrint(
      {required this.ip,
      this.connectionType = ConnectionType.network,
      required this.name,
      this.paperSize = PaperSize.mm80,
      this.profile,
      this.profileName = 'default',
      PrinterVendor? vendor,
      this.cyrillicEncoding = CyrillicEncoding.auto}) {
    if (vendor != null) {
      profileName = vendor.profileName;
    }
  }

  /// Code table name for ESC/POS command (e.g. 'CP866', 'CP1251')
  String get _codeTableName {
    if (cyrillicEncoding == CyrillicEncoding.auto) {
      return detectBestEncoding(profileName, null).codeTableName;
    }
    return cyrillicEncoding.codeTableName;
  }

  /// Charset name for CharsetConverter (e.g. 'CP866', 'windows-1251')
  String get _charsetName {
    if (cyrillicEncoding == CyrillicEncoding.auto) {
      return detectBestEncoding(profileName, null).charsetName;
    }
    return cyrillicEncoding.charsetName;
  }

  NumberFormat numberFormatter = NumberFormat("#,##0", "en_US");
  String formattedNumber(double number) {
    return numberFormatter.format(number).replaceAll(',', ' ');
  }

  int get _maxCharsPerLine => paperSize.value == PaperSize.mm58.value ? 32 : 40;

  Future<Generator> _createGenerator() async {
    final profile1 = await CapabilityProfile.load(name: profileName);
    return Generator(paperSize, profile ?? profile1);
  }

  static List<String> _wrap(String s, int max) {
    final words = s.split(RegExp(r'\s+'));
    final lines = <String>[];
    var buf = '';
    for (final w in words) {
      if (buf.isEmpty) {
        buf = w;
      } else if ((buf.length + 1 + w.length) <= max) {
        buf = '$buf $w';
      } else {
        lines.add(buf);
        buf = w;
      }
    }
    if (buf.isNotEmpty) lines.add(buf);
    return lines;
  }

  static String _padCenter(String line, int width) {
    if (line.length >= width) return line;
    final left = ((width - line.length) / 2).floor();
    return ' ' * left + line;
  }

  static String _sanitize(String s) => s
      .replaceAll('\u00A0', ' ')
      .replaceAll(RegExp(r'[\u0000-\u001F\u007F]'), '');

  Future<List<int>> testTicket() async {
    final generator = await _createGenerator();
    final now = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    List<int> bytes = [];
    bytes += generator.setGlobalCodeTable(_codeTableName);
    bytes += generator.text('Test page',
        styles: const PosStyles(
            align: PosAlign.center,
            bold: true,
            height: PosTextSize.size2,
            width: PosTextSize.size2),
        linesAfter: 1);
    bytes += generator.hr();
    bytes += generator.textEncoded(await getEncoded('Printer: $name'));
    bytes += generator.textEncoded(await getEncoded('IP: $ip'));
    bytes += generator.text('Profile: $profileName');
    bytes += generator.text('Connection: ${connectionType.name}');
    bytes += generator
        .text('Paper: ${paperSize == PaperSize.mm58 ? "58mm" : "80mm"}');
    bytes += generator.textEncoded(await getEncoded('Date: $now'));
    bytes += generator.hr();
    bytes += generator.cut();
    return bytes;
  }

  /// Тестовая печать кириллицы с разными code page для поиска правильной кодировки.
  /// Печатает "Привет Мир" с code page от [startPage] до [endPage].
  /// Используйте этот метод чтобы найти правильную кодировку для вашего принтера.
  Future<List<int>> testCyrillicCodePages({
    int startPage = 0,
    int endPage = 50,
  }) async {
    final generator = await _createGenerator();
    List<int> bytes = [];

    final testText = "Привет Мир";

    bytes += generator.text('=== Cyrillic Code Page Test ===',
        styles: const PosStyles(align: PosAlign.center));
    bytes += generator.emptyLines(1);

    // Тестируем CP866
    bytes += generator.text('CP866 encoding:');
    bytes += generator.setGlobalCodeTable('CP866');
    bytes +=
        generator.textEncoded(await CharsetConverter.encode('CP866', testText));
    bytes += generator.emptyLines(1);

    // Тестируем CP1251
    bytes += generator.text('CP1251 encoding:');
    bytes += generator.setGlobalCodeTable('CP1251');
    bytes += generator
        .textEncoded(await CharsetConverter.encode('windows-1251', testText));
    bytes += generator.emptyLines(1);

    // Тестируем прямые code page номера с CP866 кодировкой
    bytes += generator.text('Direct code pages (CP866 encoded):');
    for (int page = startPage; page <= endPage; page++) {
      // Устанавливаем code page напрямую через ESC t n
      bytes += [0x1B, 0x74, page]; // ESC t n
      bytes += generator.text('Page $page: ');
      bytes += await CharsetConverter.encode('CP866', testText);
      bytes += generator.emptyLines(1);
    }

    // Тестируем прямые code page номера с CP1251 кодировкой
    bytes += generator.text('Direct code pages (CP1251 encoded):');
    for (int page = startPage; page <= endPage; page++) {
      // Устанавливаем code page напрямую через ESC t n
      bytes += [0x1B, 0x74, page]; // ESC t n
      bytes += generator.text('Page $page: ');
      bytes += await CharsetConverter.encode('windows-1251', testText);
      bytes += generator.emptyLines(1);
    }

    bytes += generator.feed(2);
    bytes += generator.cut();
    return bytes;
  }

  Future<List<int>> generateOrderCheck({
    required int orderNum,
    required String type,
    required String user,
    required String time,
    bool isSound = true,
  }) async {
    final generator = await _createGenerator();
    List<int> bytes = [];
    bytes += generator.setGlobalCodeTable(_codeTableName);
    bytes += generator.row([
      PosColumn(width: 1),
      PosColumn(
          textEncoded: await getEncoded(
            "Ваш номер очереди",
          ),
          styles: const PosStyles(
            align: PosAlign.center,
            width: PosTextSize.size1,
            bold: false,
            height: PosTextSize.size1,
          ),
          width: 11)
    ]);

    bytes += generator.row([
      PosColumn(width: 1),
      PosColumn(
          textEncoded: await getEncoded(orderNum.toString()),
          styles: const PosStyles(
              align: PosAlign.center,
              width: PosTextSize.size5,
              height: PosTextSize.size5,
              bold: true),
          width: 11),
    ]);

    bytes += generator.row([
      PosColumn(
        textEncoded: await getEncoded("Врач:  "),
        width: 1,
        styles: const PosStyles(
            align: PosAlign.left,
            width: PosTextSize.size1,
            height: PosTextSize.size1,
            bold: false),
      ),
      PosColumn(
          textEncoded: await getEncoded(user),
          styles: const PosStyles(
              align: PosAlign.left,
              width: PosTextSize.size1,
              height: PosTextSize.size1,
              bold: false),
          width: 11),
    ]);

    bytes += generator.row([
      PosColumn(
        textEncoded: await getEncoded("Тип услиги:  "),
        width: 1,
        styles: const PosStyles(
            align: PosAlign.left,
            width: PosTextSize.size1,
            height: PosTextSize.size1,
            bold: false),
      ),
      PosColumn(
          textEncoded: await getEncoded(
              type == "slow" ? "Обычная процедура" : "Быстрая процедура"),
          styles: const PosStyles(
              align: PosAlign.left,
              width: PosTextSize.size1,
              height: PosTextSize.size1,
              bold: false),
          width: 11),
    ]);

    bytes += generator.hr();
    bytes += generator.textEncoded(
      await getEncoded("Время и дата выдачи"),
      styles: const PosStyles(
          align: PosAlign.center,
          width: PosTextSize.size1,
          height: PosTextSize.size1,
          bold: false),
    );
    bytes += generator.textEncoded(
      await getEncoded(time),
      styles: const PosStyles(
          align: PosAlign.center,
          width: PosTextSize.size1,
          height: PosTextSize.size1,
          bold: false),
    );
    bytes += generator.cut();
    if (isSound) {
      bytes += generator.beep();
    }
    bytes += generator.reset();
    return bytes;
  }

  Future<List<int>> generateCheck(
      {required int orderId,
      required String employee,
      required String department,
      required String time,
      required String currentTime,
      bool isSound = true,
      String? floor,
      String? table,
      required List<Map<String, dynamic>> orders}) async {
    final generator = await _createGenerator();
    List<int> bytes = [];
    bytes += generator.setGlobalCodeTable(_codeTableName);
    bytes += generator.textEncoded(await getEncoded("Счет №: $orderId"),
        styles: const PosStyles(
            align: PosAlign.center,
            width: PosTextSize.size1,
            height: PosTextSize.size1));
    // Этаж и стол крупно: повар и официант ищут по ним, куда нести заказ.
    if (floor != null && floor.trim().isNotEmpty) {
      bytes += generator.textEncoded(await getEncoded("Этаж: ${floor.trim()}"),
          styles: const PosStyles(bold: true));
    }
    if (table != null && table.trim().isNotEmpty) {
      bytes += generator.textEncoded(await getEncoded("Стол: ${table.trim()}"),
          styles: const PosStyles(
              bold: true, width: PosTextSize.size2, height: PosTextSize.size2));
    }
    bytes += generator.textEncoded(await getEncoded("Сотрудник: $employee"));
    bytes += generator.textEncoded(await getEncoded("Отдел: $department"));
    bytes +=
        generator.textEncoded(await getEncoded("Распечатано: $currentTime"));
    bytes += generator.hr();
    for (Map<String, dynamic> orderItem in orders) {
      bytes += generator.row([
        PosColumn(
          textEncoded: await getEncoded(orderItem["name"]),
          width: 9,
        ),
        PosColumn(
          text: "${orderItem["amount"]}",
          width: 3,
        )
      ]);
    }
    bytes += generator.hr();
    bytes += generator.reset();
    bytes +=
        generator.text(time, styles: const PosStyles(align: PosAlign.center));
    bytes += generator.feed(2);
    bytes += generator.cut();
    if (isSound) {
      bytes += generator.beep();
    }
    bytes += generator.reset();
    return bytes;
  }

  /// Приводит ISO-дату (бэк отдаёт её в UTC) к локальному времени кассы.
  /// Формат совпадает с DateFormatter.dateDotTimeFormat в приложении order,
  /// которым отформатирована строка времени печати внизу чека.
  String _formatShiftDate(String? isoDate) {
    if (isoDate == null || isoDate.isEmpty) return '';
    try {
      final dateTime = DateTime.parse(isoDate).toLocal();
      return DateFormat('dd.MM.yyyy HH:mm:ss').format(dateTime);
    } catch (e) {
      return isoDate;
    }
  }

  Future<List<int>> generateShift({
    required Map<String, dynamic> shiftData,
    required String time,
    bool isSound = true,
  }) async {
    Shift shift = Shift.fromJson(shiftData);
    final generator = await _createGenerator();
    List<int> bytes = [];

    bytes += generator.setGlobalCodeTable(_codeTableName);
    bytes += generator.textEncoded(await getEncoded("ID смены: ${shift.id}"));
    bytes += generator.textEncoded(
        await getEncoded("Филиал: ${shift.user?.filial?.name_ru ?? ''}"));
    bytes += generator.textEncoded(
        await getEncoded("Начало: ${_formatShiftDate(shift.openedAt)}"));
    bytes += generator.textEncoded(
        await getEncoded("Конец: ${_formatShiftDate(shift.closedAt)}"));
    bytes += generator.textEncoded(await getEncoded(
        "Ответственный: ${shift.user?.surname ?? ''} ${shift.user?.firstname ?? ''}"));
    bytes += generator.hr();

    if (shift.earned != null) {
      final earned = shift.earned!;

      // Closed orders section (Сумма к сдаче).
      // `sum` из смены - это ПОЛНЫЙ оборот заказов, а terminal/transfer -
      // его части, поэтому наличка выводится вычитанием, а не как sum.
      final closedTotal = earned.closed.sum;
      final closedCash = closedTotal -
          earned.closed.terminal -
          earned.closed.transferByCard -
          earned.closed.bankTransfer;
      bytes += generator.textEncoded(await getEncoded("СУММА К СДАЧЕ"),
          linesAfter: 1);
      bytes += generator.textEncoded(
          await getEncoded("Наличка: ${formattedNumber(closedCash)}"));
      bytes += generator.textEncoded(await getEncoded(
          "Терминал: ${formattedNumber(earned.closed.terminal)}"));
      bytes += generator.textEncoded(await getEncoded(
          "Перевод: ${formattedNumber(earned.closed.transferByCard)}"));
      bytes += generator.textEncoded(await getEncoded(
          "Перечисление: ${formattedNumber(earned.closed.bankTransfer)}"));

      bytes += generator.textEncoded(
          await getEncoded("Итого: ${formattedNumber(closedTotal)}"));
      // Справочно: часть закрытых счетов закрыта не кассиром, а из админки.
      if ((earned.closedByOthersCount ?? 0) > 0) {
        bytes += generator.textEncoded(await getEncoded(
            "из них закрыто из админки: ${earned.closedByOthersCount}, ${formattedNumber(earned.closedByOthersSum ?? 0)}"));
      }
      bytes += generator.hr();

      // Погашения долгов из админки: не выручка, печатаем по способам.
      final debtRepayment = earned.debtRepayment;
      if (debtRepayment != null && debtRepayment.count > 0) {
        bytes += generator.textEncoded(await getEncoded("ПОГАШЕНИЯ ДОЛГОВ"),
            linesAfter: 1);
        for (final row in [
          ("Наличка", debtRepayment.cash),
          ("Терминал", debtRepayment.terminal),
          ("Перевод", debtRepayment.transferByCard),
          ("Перечисление", debtRepayment.bankTransfer),
        ]) {
          if (row.$2 != 0) {
            bytes += generator.textEncoded(
                await getEncoded("${row.$1}: ${formattedNumber(row.$2)}"));
          }
        }
        bytes += generator.hr();
      }

      // Deductions section
      bytes += generator.textEncoded(await getEncoded("ВЫЧЕТЫ"), linesAfter: 1);
      bytes += generator.textEncoded(
          await getEncoded("Скидки: ${formattedNumber(earned.discount)}"));
      bytes += generator.textEncoded(
          await getEncoded("Долги: ${formattedNumber(earned.debt)}"));
      bytes += generator.textEncoded(
          await getEncoded("Расходы: ${formattedNumber(earned.wasted)}"));
      bytes += generator.textEncoded(
          await getEncoded("Возвраты: ${formattedNumber(earned.refund.sum)}"));

      // Вычеты разнородны: расход (wasted) всегда наличный (у Waste нет
      // разбивки по оплате), а возврат закрывается тем же сплитом, что и
      // обычный заказ, - у него есть terminal/transfer_by_card/bank_transfer.
      // Берём в "Ушло из кассы" только наличную часть возврата, иначе
      // безналичный возврат печатался бы как недостача в кассе - тот же
      // обман, что и старый "ОСТАТОК В КАССЕ".
      final refundCash = earned.refund.sum -
          earned.refund.terminal -
          earned.refund.transferByCard -
          earned.refund.bankTransfer;
      final cashOutTotal = refundCash + earned.wasted;
      final notReceivedTotal = earned.discount + earned.debt;
      // ЧИСТАЯ ВЫРУЧКА считается от полных сумм: независимо от способа
      // оплаты возврат одинаково уменьшает выручку смены, поэтому здесь
      // используется earned.refund.sum целиком, а не наличная часть.
      final deductionsTotal =
          earned.discount + earned.debt + earned.wasted + earned.refund.sum;
      bytes += generator.textEncoded(await getEncoded(
          "Ушло из кассы: ${formattedNumber(cashOutTotal)}"));
      bytes += generator.textEncoded(await getEncoded(
          "Недополучено: ${formattedNumber(notReceivedTotal)}"));
      bytes += generator.hr();

      // Сверка наличных с разменом. Печатаем только если сервер прислал
      // cash_balance (старые смены и старый бэк его не знают).
      final cashBalance = earned.cashBalance;
      if (cashBalance != null) {
        final maxChars = _maxCharsPerLine;
        Future<void> line(String text) async {
          bytes += generator.textEncoded(await getEncoded(text));
        }

        bytes += generator.textEncoded(await getEncoded("НАЛИЧНЫЕ В КАССЕ"),
            linesAfter: 1);
        await line("Нач. остаток: ${formattedNumber(cashBalance.opening)}");
        final opening = earned.openingCash;
        if (opening != null) {
          if (opening.source == 'manual') {
            await line("введён вручную");
          } else if (opening.source == 'auto') {
            await line("не подтверждён");
          } else if (opening.source == 'carried' &&
              opening.leftAmount != null) {
            final accepted = formattedNumber(opening.amount);
            final left = formattedNumber(opening.leftAmount!);
            final joined = "принят $accepted из $left";
            if (joined.length <= maxChars) {
              await line(joined);
            } else {
              await line("принят $accepted");
              await line("из $left");
            }
          }
        }
        await line("Ожидалось: ${formattedNumber(cashBalance.expected)}");
        if ((cashBalance.debtRepaymentCash ?? 0) > 0) {
          await line(
              "в т.ч. погаш.: ${formattedNumber(cashBalance.debtRepaymentCash!)}");
        }
        // Наличные курьеров: собранное ещё не в кассе, сданное уже в ней.
        // Подписи короткие: 58 мм ленты - 32 символа.
        if ((cashBalance.couriersCollected ?? 0) > 0) {
          await line(
              "У курьеров: -${formattedNumber(cashBalance.couriersCollected!)}");
        }
        if ((cashBalance.couriersSettled ?? 0) > 0) {
          await line(
              "Сдано курьер.: ${formattedNumber(cashBalance.couriersSettled!)}");
        }
        if ((cashBalance.couriersDiscrepancy ?? 0) != 0) {
          await line(
              "Расх. курьер.: ${formattedNumber(cashBalance.couriersDiscrepancy!)}");
        }
        if (cashBalance.actual != null) {
          await line("Факт: ${formattedNumber(cashBalance.actual!)}");
        }
        if (cashBalance.difference != null) {
          await line("Разница: ${formattedNumber(cashBalance.difference!)}");
        }
        if ((earned.courierCashOutstanding ?? 0) > 0) {
          await line(
              "Долг курьеров: ${formattedNumber(earned.courierCashOutstanding!)}");
        }
        await line("На размен: ${formattedNumber(cashBalance.leftForNext)}");
        if (cashBalance.handedOver != null) {
          await line(
              "Сдать наличными: ${formattedNumber(cashBalance.handedOver!)}");
        }
        bytes += generator.hr();
      }

      // Open orders section (Незакрытые заказы). Счёт ещё не оплачен, поэтому
      // разбивка по видам оплаты тут не значима - важен возраст: сколько
      // открыто в эту смену, а сколько висит с прошлых (именно старые
      // зависшие заказы месяцами искажали этот блок чека). carried_over -
      // справочная величина, в ЧИСТУЮ ВЫРУЧКУ и вычеты не входит.
      //
      // Если бэк ещё не прислал carried_over (старая версия pos_order),
      // разбивку по возрасту не печатаем вовсе - earned.open по старой
      // логике включает вообще все незакрытые заказы филиала, и подписанная
      // "Эта смена" строка с этой суммой будет враньём того же рода, какое
      // мы чиним. Печатаем один общий итог без обещания разбивки.
      final openThisShift = earned.open.sum;
      // Безналичная часть незакрытых заказов - деньги, которые уже прошли
      // через терминал/перевод/перечисление, но в СУММУ К СДАЧЕ не попали,
      // т.к. счёт не закрыт. Без этой строки управляющий не сводит Z-отчёт
      // терминала с чеком смены. Считается только из open, если carried_over
      // не пришёл от бэка - те же соображения, что и для остальной разбивки.
      final openNonCash = earned.open.terminal +
          earned.open.transferByCard +
          earned.open.bankTransfer;
      var nonCashTotal = openNonCash;
      bytes += generator.textEncoded(await getEncoded("НЕЗАКРЫТЫЕ ЗАКАЗЫ"),
          linesAfter: 1);
      if (earned.carriedOver != null) {
        final carriedOverSum = earned.carriedOver!.sum;
        nonCashTotal += earned.carriedOver!.terminal +
            earned.carriedOver!.transferByCard +
            earned.carriedOver!.bankTransfer;
        // Короткие подписи не случайны: на 58-мм ленте (32 символа) полное
        // "Висят с прошлых смен: " не оставляет места для суммы в сотни
        // миллионов - именно такие суммы и накапливаются в carried_over.
        bytes += generator.textEncoded(await getEncoded(
            "Эта смена: ${formattedNumber(openThisShift)}"));
        bytes += generator.textEncoded(await getEncoded(
            "С прошлых смен: ${formattedNumber(carriedOverSum)}"));
        bytes += generator.textEncoded(await getEncoded(
            "Итого: ${formattedNumber(openThisShift + carriedOverSum)}"));
      } else {
        bytes += generator.textEncoded(
            await getEncoded("Итого: ${formattedNumber(openThisShift)}"));
      }
      // Печатается всегда, даже при нуле - по тому же принципу, что и
      // остальные суммовые строки чека (см. "Терминал: 0" выше): ноль -
      // это тоже информация, а не повод молчать про строку.
      bytes += generator.textEncoded(
          await getEncoded("в т.ч. безналом: ${formattedNumber(nonCashTotal)}"));
      bytes += generator.hr();

      // Prepayment section
      if (earned.prepayment != null) {
        final prepay = earned.prepayment!;
        final prepayTotal = prepay.cash +
            prepay.terminal +
            prepay.transferByCard +
            prepay.bankTransfer;
        if (prepayTotal > 0) {
          bytes += generator.textEncoded(await getEncoded("ПРЕДОПЛАТЫ"),
              linesAfter: 1);
          bytes += generator.textEncoded(
              await getEncoded("Наличка: ${formattedNumber(prepay.cash)}"));
          bytes += generator.textEncoded(await getEncoded(
              "Терминал: ${formattedNumber(prepay.terminal)}"));
          bytes += generator.textEncoded(await getEncoded(
              "Перевод: ${formattedNumber(prepay.transferByCard)}"));
          bytes += generator.textEncoded(await getEncoded(
              "Перечисление: ${formattedNumber(prepay.bankTransfer)}"));
          bytes += generator.textEncoded(
              await getEncoded("Итого: ${formattedNumber(prepayTotal)}"));
          bytes += generator.hr();
        }
      }

      // Current amount section (entered by cashier)
      if (earned.currentAmount != null) {
        final current = earned.currentAmount!;
        // Здесь наоборот: кассир вбивает наличные отдельным полем `sum`,
        // терминал и перевод - своими, поэтому итог складывается.
        final currentCash = current.sum;
        final currentTotal = current.sum +
            current.terminal +
            current.transferByCard +
            current.bankTransfer;
        bytes += generator.textEncoded(await getEncoded("ФАКТ. СУММА В КАССЕ"),
            linesAfter: 1);
        bytes += generator.textEncoded(
            await getEncoded("Наличка: ${formattedNumber(currentCash)}"));
        bytes += generator.textEncoded(
            await getEncoded("Терминал: ${formattedNumber(current.terminal)}"));
        bytes += generator.textEncoded(await getEncoded(
            "Перевод: ${formattedNumber(current.transferByCard)}"));
        bytes += generator.textEncoded(await getEncoded(
            "Перечисление: ${formattedNumber(current.bankTransfer)}"));
        bytes += generator.textEncoded(
            await getEncoded("Итого: ${formattedNumber(currentTotal)}"));
        bytes += generator.hr();
      }

      // Final totals
      final netTotal = closedTotal - deductionsTotal;
      bytes += generator.textEncoded(
          await getEncoded("ЧИСТАЯ ВЫРУЧКА: ${formattedNumber(netTotal)}"),
          linesAfter: 1);
    }

    bytes += generator.hr();
    bytes += generator.text(time);
    bytes += generator.feed(2);
    bytes += generator.cut();
    bytes += generator.drawer();
    if (isSound) {
      bytes += generator.beep();
    }
    return bytes;
  }

  Future<List<int>> generateReceipt(
      {required String companyName,
      String? comment,
      required int orderId,
      required int orderNum,
      required String employee,
      required String time,
      required double allSum,
      required double cash,
      required double terminal,
      required double transferByCard,
      double bankTransfer = 0,
      required double discount,
      required double percent,
      required String orderType,
      bool isSound = true,
      Image? barcodeImg,
      int? hours,
      int? minutes,
      double? tablePrice,
      String? tableName,
      String? createdAt,
      String? closedAt,
      String? flagName,
      required List<Map<String, dynamic>> orders}) async {
    double tableTotalPrice = tablePrice != null
        ? ((hours != null
                ? (hours + (minutes != null ? (minutes / 60) : 0))
                : 1) *
            tablePrice)
        : 0;
    final generator = await _createGenerator();
    List<int> bytes = [];
    int maxCharsPerLine = _maxCharsPerLine;

    final lines = _wrap(companyName, maxCharsPerLine);

    bytes += generator.setGlobalCodeTable(_codeTableName);
    for (final raw in lines) {
      final padded = _padCenter(_sanitize(raw), maxCharsPerLine);

      List<int> encodedBytes =
          await CharsetConverter.encode(_charsetName, padded);

      Uint8List encoded = Uint8List.fromList(encodedBytes);

      bytes.addAll(generator.textEncoded(
        encoded,
        styles: const PosStyles(
          align: PosAlign.center,
          bold: true,
          width: PosTextSize.size1,
          height: PosTextSize.size2,
        ),
      ));
    }
    bytes += generator.row([
      PosColumn(width: 1),
      PosColumn(
        textEncoded: await getEncoded("Счет №: $orderNum"),
        width: 11,
      )
    ]);
    if (flagName != null && flagName.isNotEmpty) {
      bytes += generator.row([
        PosColumn(width: 1),
        PosColumn(
          textEncoded: await getEncoded("Меню: $flagName"),
          width: 11,
        )
      ]);
    }
    bytes += generator.hr();
    bytes += generator.reset();
    bytes += generator.textEncoded(await getEncoded("Тип счета: $orderType"),
        styles: const PosStyles(align: PosAlign.left));
    bytes += generator.textEncoded(await getEncoded("Распечатано: $time"),
        styles: const PosStyles(align: PosAlign.left));
    if (createdAt != null) {
      bytes += generator.textEncoded(await getEncoded("Начало: $createdAt"),
          styles: const PosStyles(align: PosAlign.left));
    }
    if (closedAt != null) {
      bytes += generator.textEncoded(await getEncoded("Конец: $closedAt"),
          styles: const PosStyles(align: PosAlign.left));
    }
    bytes +=
        generator.textEncoded(await getEncoded("Ответственный: $employee"));
    if (comment != null && comment.isNotEmpty) {
      bytes += generator.textEncoded(await getEncoded("Коммент: $comment"));
    }
    bytes += generator.hr();
    for (Map<String, dynamic> orderItem in orders) {
      if (!orderItem["isVisible"]) continue;
      bytes += generator.row([
        PosColumn(
            textEncoded: await getEncoded(orderItem["name"]),
            width: 12,
            styles: const PosStyles(
              bold: true,
              underline: true,
            )),
      ]);
      bytes += generator.row([
        PosColumn(
          text: "",
          width: paperSize.value == PaperSize.mm58.value ? 1 : 4,
        ),
        PosColumn(
          text:
              "${orderItem["amount"]} * ${formattedNumber(double.parse(orderItem["price"].toString()))}",
          width: paperSize.value == PaperSize.mm58.value ? 6 : 4,
        ),
        PosColumn(
          text: formattedNumber(orderItem["amount"] * orderItem["price"]),
          width: paperSize.value == PaperSize.mm58.value ? 5 : 4,
        )
      ]);
    }

    if (tableName != null &&
        tablePrice != null &&
        (hours != null || minutes != null)) {
      bytes += generator.row([
        PosColumn(
            textEncoded: await getEncoded(tableName),
            width: 12,
            styles: const PosStyles(
              bold: true,
              underline: true,
            )),
      ]);
      bytes += generator.row([
        PosColumn(
          text: "",
          width: paperSize.value == PaperSize.mm58.value ? 1 : 4,
        ),
        PosColumn(
          text: "${hours ?? 1}:$minutes * ${formattedNumber(tablePrice)}",
          width: paperSize.value == PaperSize.mm58.value ? 6 : 4,
        ),
        PosColumn(
          text: formattedNumber(tableTotalPrice),
          width: paperSize.value == PaperSize.mm58.value ? 5 : 4,
        )
      ]);
    }

    bytes += generator.hr();
    if (percent > 0) {
      bytes += generator.row([
        PosColumn(
          textEncoded: await getEncoded("Обслуживание $percent%: "),
          width: 9,
        ),
        PosColumn(
          textEncoded: await getEncoded(
              formattedNumber(allSum * percent / (100 + percent))),
          width: 3,
        )
      ]);
    }
    bytes += generator.row([
      PosColumn(
        textEncoded: await getEncoded("Сумма заказа:"),
        width: 9,
      ),
      PosColumn(
        textEncoded:
            await getEncoded(formattedNumber(allSum + tableTotalPrice)),
        width: 3,
      )
    ]);
    bytes += generator.row([
      PosColumn(
        textEncoded: await getEncoded("Наличные:"),
        width: 9,
      ),
      PosColumn(
        textEncoded: await getEncoded(formattedNumber(cash)),
        width: 3,
      )
    ]);
    if (terminal > 0) {
      bytes += generator.row([
        PosColumn(
          textEncoded: await getEncoded("Терминал:"),
          width: 9,
        ),
        PosColumn(
          textEncoded: await getEncoded(formattedNumber(terminal)),
          width: 3,
        )
      ]);
    }
    if (transferByCard > 0) {
      bytes += generator.row([
        PosColumn(
          textEncoded: await getEncoded("Перевод на карту:"),
          width: 9,
        ),
        PosColumn(
          textEncoded: await getEncoded(formattedNumber(transferByCard)),
          width: 3,
        )
      ]);
    }
    if (bankTransfer > 0) {
      bytes += generator.row([
        PosColumn(
          textEncoded: await getEncoded("Перечисление:"),
          width: 9,
        ),
        PosColumn(
          textEncoded: await getEncoded(formattedNumber(bankTransfer)),
          width: 3,
        )
      ]);
    }
    if (discount > 0) {
      bytes += generator.row([
        PosColumn(
          textEncoded: await getEncoded("Скидка:"),
          width: 9,
        ),
        PosColumn(
          textEncoded: await getEncoded(formattedNumber(discount)),
          width: 3,
        )
      ]);
    }
    maxCharsPerLine = paperSize.value == PaperSize.mm58.value ? 17 : 25;
    final line = _wrap(
        "Итого: ${formattedNumber(double.parse(((allSum - discount + tableTotalPrice) / 100).toStringAsFixed(2)).round() * 100)}",
        maxCharsPerLine);

    bytes += generator.setGlobalCodeTable(_codeTableName);
    for (final raw in line) {
      final padded = _padCenter(_sanitize(raw), maxCharsPerLine);

      List<int> encodedBytes =
          await CharsetConverter.encode(_charsetName, padded);

      Uint8List encoded = Uint8List.fromList(encodedBytes);

      bytes.addAll(generator.textEncoded(
        encoded,
        styles: const PosStyles(
          align: PosAlign.center,
          bold: true,
          width: PosTextSize.size2,
          height: PosTextSize.size2,
        ),
      ));
    }

    bytes += generator.feed(2);
    if (barcodeImg != null) {
      bytes += generator.imageRaster(barcodeImg, align: PosAlign.center);
    }

    bytes += generator.cut();
    bytes += generator.drawer();
    if (isSound) {
      bytes += generator.beep();
    }
    bytes += generator.reset();
    return bytes;
  }

  @Deprecated('Use generateReceipt instead')
  Future<List<int>> generateReciept(
      {required String companyName,
      String? comment,
      required int orderId,
      required int orderNum,
      required String employee,
      required String time,
      required double allSum,
      required double cash,
      required double terminal,
      required double transferByCard,
      double bankTransfer = 0,
      required double discount,
      required double percent,
      required String orderType,
      bool isSound = true,
      Image? barcodeImg,
      int? hours,
      int? minutes,
      double? tablePrice,
      String? tableName,
      String? createdAt,
      String? closedAt,
      String? flagName,
      required List<Map<String, dynamic>> orders}) {
    return generateReceipt(
      companyName: companyName,
      comment: comment,
      orderId: orderId,
      orderNum: orderNum,
      employee: employee,
      time: time,
      allSum: allSum,
      cash: cash,
      terminal: terminal,
      transferByCard: transferByCard,
      bankTransfer: bankTransfer,
      discount: discount,
      percent: percent,
      orderType: orderType,
      isSound: isSound,
      barcodeImg: barcodeImg,
      hours: hours,
      minutes: minutes,
      tablePrice: tablePrice,
      tableName: tableName,
      createdAt: createdAt,
      closedAt: closedAt,
      flagName: flagName,
      orders: orders,
    );
  }

  void printRawData(String printerName, List<int> data) {
    final printerNamePtr = printerName.toNativeUtf16();
    final phPrinter = calloc<HANDLE>();

    // 1. Open printer
    final openResult = OpenPrinter(printerNamePtr, phPrinter, nullptr);
    if (openResult == 0) {
      print('Failed to open printer: ${GetLastError()}');
      calloc.free(printerNamePtr);
      calloc.free(phPrinter);
      return;
    }

    // 2. Start document — store native string pointers so they can be freed
    final pDocName = 'ESC/POS RAW Document'.toNativeUtf16();
    final pDatatype = 'RAW'.toNativeUtf16();
    final docInfo = calloc<DOC_INFO_1>()
      ..ref.pDocName = pDocName
      ..ref.pOutputFile = nullptr
      ..ref.pDatatype = pDatatype;

    if (StartDocPrinter(phPrinter.value, 1, docInfo) == 0) {
      print('Failed to start document: ${GetLastError()}');
      ClosePrinter(phPrinter.value);
      calloc.free(printerNamePtr);
      calloc.free(phPrinter);
      calloc.free(pDocName);
      calloc.free(pDatatype);
      calloc.free(docInfo);
      return;
    }

    Pointer<Uint8>? lpData;
    Pointer<Uint32>? bytesWritten;
    try {
      StartPagePrinter(phPrinter.value);

      // 3. Send RAW content
      lpData = calloc<Uint8>(data.length);
      for (var i = 0; i < data.length; i++) {
        lpData[i] = data[i];
      }

      bytesWritten = calloc<Uint32>();
      WritePrinter(phPrinter.value, lpData, data.length, bytesWritten);

      print('Print completed!');
    } finally {
      // 4. End print job
      EndPagePrinter(phPrinter.value);
      EndDocPrinter(phPrinter.value);
      ClosePrinter(phPrinter.value);

      // 5. Cleanup
      calloc.free(printerNamePtr);
      calloc.free(phPrinter);
      if (lpData != null) calloc.free(lpData);
      if (bytesWritten != null) calloc.free(bytesWritten);
      calloc.free(pDocName);
      calloc.free(pDatatype);
      calloc.free(docInfo);
    }
  }

  Future<bool> printTicket(List<int> ticket) async {
    final stopwatch = Stopwatch()..start();
    if (connectionType == ConnectionType.usb) {
      try {
        final data = [..._escReset, ...ticket];
        printRawData(ip, data);
        stopwatch.stop();
        print(
            'Время выполнения не print $ip :${stopwatch.elapsedMilliseconds} мс');
        return true;
      } catch (e, st) {
        stopwatch.stop();
        print(
            'Время выполнения не print $ip :${stopwatch.elapsedMilliseconds} мс');
        print('Ошибка при печати по USB: $e\n$st');
        return false;
      }
    } else if (connectionType == ConnectionType.network) {
      final printer = PrinterNetworkManager(ip);

      PosPrintResult connect =
          await printer.connect(timeout: Duration(seconds: 2));

      stopwatch.stop();
      print(
          'Время выполнения подключения с $ip :${stopwatch.elapsedMilliseconds} мс');
      stopwatch.start();
      if (connect == PosPrintResult.success) {
        try {
          PosPrintResult printing = await printer.printTicket(ticket);

          stopwatch.stop();
          print(
              'Время выполнения print $ip :${stopwatch.elapsedMilliseconds} мс');
          return printing.msg == "Success" ? true : false;
        } finally {
          printer.disconnect();
        }
      } else {
        printer.disconnect();
      }
    }
    stopwatch.stop();
    print('Время выполнения не print $ip :${stopwatch.elapsedMilliseconds} мс');
    return false;
  }

  Future<Uint8List> getEncoded(String text) async {
    final encoded = await CharsetConverter.encode(_charsetName, text);
    return encoded;
  }

  /// Возвращает имя code table для ESC/POS команды setGlobalCodeTable
  String get codeTableName => detectBestEncoding(profileName, null).codeTableName;
}
