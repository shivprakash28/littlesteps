import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../../app/providers.dart';
import '../../data/models/models.dart';
import 'vaccination_qr.dart';

class PdfCardService {
  static Future<void> printCard(
    BuildContext context,
    WidgetRef ref,
    ChildProfile child,
  ) async {
    try {
      final bytes = await _buildCard(ref, child);
      final safeName = child.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      await Printing.layoutPdf(
        onLayout: (_) => bytes,
        name: '${safeName}_vaccination_record.pdf',
      );
    } catch (_) {
      _showError(context);
    }
  }

  static Future<void> shareCard(
    BuildContext context,
    WidgetRef ref,
    ChildProfile child,
  ) async {
    try {
      final bytes = await _buildCard(ref, child);
      final safeName = child.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      await Printing.sharePdf(
        bytes: bytes,
        filename: '${safeName}_vaccination_record.pdf',
        subject: '${child.name} vaccination record',
        body: 'Vaccination record generated on this device.',
      );
    } catch (_) {
      _showError(context);
    }
  }

  static Future<void> shareEmergencyCard(
    BuildContext context,
    ChildProfile child,
  ) async {
    try {
      final pdf = pw.Document();
      pdf.addPage(
        pw.Page(
          pageFormat: PdfPageFormat.a5,
          margin: const pw.EdgeInsets.all(24),
          build: (context) => pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text(
                'Emergency information',
                style: pw.TextStyle(
                  fontSize: 21,
                  fontWeight: pw.FontWeight.bold,
                  color: PdfColor.fromHex('#286247'),
                ),
              ),
              pw.SizedBox(height: 14),
              pw.Text(
                child.name,
                style: pw.TextStyle(
                  fontSize: 18,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
              pw.Text(
                'Date of birth: ${DateFormat('d MMM yyyy').format(child.birthDate)}',
              ),
              if (child.bloodGroup?.isNotEmpty == true)
                pw.Text('Blood group: ${child.bloodGroup}'),
              pw.SizedBox(height: 14),
              for (final fact in <String, String?>{
                'Allergies': child.allergies,
                'Doctor / clinic': child.doctorName,
                'Doctor contact': child.doctorContact,
                'Emergency contact': child.emergencyContact,
                'Emergency phone': child.emergencyPhone,
                'Notes': child.notes,
              }.entries)
                if (fact.value?.trim().isNotEmpty == true)
                  pw.Padding(
                    padding: const pw.EdgeInsets.only(bottom: 8),
                    child: pw.Text('${fact.key}: ${fact.value}'),
                  ),
              pw.Spacer(),
              pw.Text(
                'LittleSteps · Shared by the parent · Verify this information with the caregiver.',
                style: const pw.TextStyle(
                  fontSize: 8,
                  color: PdfColors.grey700,
                ),
              ),
            ],
          ),
        ),
      );
      final safeName = child.name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
      await Printing.sharePdf(
        bytes: await pdf.save(),
        filename: '${safeName}_emergency_information.pdf',
        subject: '${child.name} emergency information',
      );
    } catch (_) {
      _showError(context);
    }
  }

  static void _showError(BuildContext context) {
    if (context.mounted)
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Unable to create or share the PDF card. Please try again.',
          ),
        ),
      );
  }

  static Future<Uint8List> _buildCard(WidgetRef ref, ChildProfile child) async {
    final controller = ref.read(appControllerProvider.notifier);
    final items = await controller.childVaccines(child.id);
    final user = ref.read(appControllerProvider).user;
    if (user == null || user.role != UserRole.parent)
      throw StateError('Parent account required.');
    final pdf = pw.Document();
    final generated = DateFormat('d MMM yyyy').format(DateTime.now());
    final completed = items.where((item) => item.status == 'completed').length;
    final pending = items.length - completed;
    pw.MemoryImage? qrImage;
    try {
      qrImage = pw.MemoryImage(await VaccinationQrCard.png(child, items));
    } catch (_) {
      // Keep the existing PDF export available if QR encoding cannot fit.
    }
    pdf.addPage(
      pw.MultiPage(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(32),
        build: (context) => [
          pw.Text(
            'Child Vaccination Record',
            style: pw.TextStyle(
              fontSize: 21,
              fontWeight: pw.FontWeight.bold,
              color: PdfColor.fromHex('#286247'),
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'LittleSteps · Generated $generated',
            style: const pw.TextStyle(fontSize: 9, color: PdfColors.grey700),
          ),
          pw.SizedBox(height: 18),
          if (qrImage != null) pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(child: pw.Text('Scan for a digital summary. QR includes the child name, date of birth and vaccine names/status dates. Share only with a trusted care provider.', style: const pw.TextStyle(fontSize: 8))),
            pw.SizedBox(width: 8), pw.Image(qrImage, width: 88, height: 88),
          ]),
          pw.SizedBox(height: 12),
          pw.Container(
            padding: const pw.EdgeInsets.all(12),
            decoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#F1F6F0'),
              borderRadius: pw.BorderRadius.circular(8),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text(
                  'Child: ${child.name}',
                  style: pw.TextStyle(
                    fontSize: 12,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 5),
                pw.Text(
                  'Date of birth: ${DateFormat('d MMM yyyy').format(child.birthDate)}',
                ),
                pw.Text('Gender: ${child.gender}'),
                pw.Text('Parent: ${user.name}'),
              ],
            ),
          ),
          pw.SizedBox(height: 12),
          pw.Text(
            'Summary: $completed completed · $pending pending',
            style: pw.TextStyle(fontWeight: pw.FontWeight.bold),
          ),
          pw.SizedBox(height: 12),
          pw.TableHelper.fromTextArray(
            headers: const [
              'Vaccine',
              'Recommended age',
              'Due date',
              'Given date',
              'Status',
              'Hospital / batch',
            ],
            data: items
                .map(
                  (i) => [
                  i.name,
                    i.ageLabel.replaceAll('–', '-').replaceAll('—', '-'),
                    DateFormat('d MMM yyyy').format(DateTime.parse(i.dueDate)),
                    i.givenDate == null
                        ? '-'
                        : DateFormat(
                            'd MMM yyyy',
                          ).format(DateTime.parse(i.givenDate!)),
                    i.status,
                    i.hospital == null || i.hospital!.isEmpty
                        ? '-'
                        : '${i.hospital}${i.batchNo == null || i.batchNo!.isEmpty ? '' : ' / ${i.batchNo}'}',
                  ],
                )
                .toList(),
            headerStyle: pw.TextStyle(
              fontSize: 8,
              fontWeight: pw.FontWeight.bold,
              color: PdfColors.white,
            ),
            headerDecoration: pw.BoxDecoration(
              color: PdfColor.fromHex('#286247'),
            ),
            cellStyle: const pw.TextStyle(fontSize: 7.5),
            cellPadding: const pw.EdgeInsets.all(5),
            border: pw.TableBorder.all(
              color: PdfColor.fromHex('#DCE5DC'),
              width: .5,
            ),
            columnWidths: {
              0: const pw.FlexColumnWidth(1.7),
              1: const pw.FlexColumnWidth(1),
              2: const pw.FlexColumnWidth(1),
              3: const pw.FlexColumnWidth(1),
              4: const pw.FlexColumnWidth(.8),
              5: const pw.FlexColumnWidth(1.5),
            },
          ),
          pw.SizedBox(height: 18),
          pw.Text(
            'This record is for tracking and does not replace advice from a qualified healthcare professional.',
            style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
          ),
        ],
      ),
    );
    return pdf.save();
  }
}
