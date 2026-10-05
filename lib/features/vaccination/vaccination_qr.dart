import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
// qr is supplied by the printing package in this locked offline environment.
// ignore: depend_on_referenced_packages
import 'package:qr/qr.dart';
import '../../data/models/models.dart';

class VaccinationQrCard {
  static String payload(ChildProfile child, List<VaccinationItem> items) {
    final detail = <Map<String,Object?>>[];
    for (final i in items) {
      detail.add({'n':i.name,'s':i.status,'d':i.givenDate ?? i.dueDate});
    }
    final value={'v':1,'app':'LittleSteps','child':child.name,'dob':child.dob,'vaccines':detail};
    final encoded=jsonEncode(value);
    // Large schedules use a compact summary so code generation stays reliable.
    if(encoded.length>1800) {
      return jsonEncode({'v':1,'app':'LittleSteps','child':child.name,'dob':child.dob,
        'completed':items.where((i)=>i.status=='completed').length,
        'upcoming':items.where((i)=>i.status=='upcoming').length,
        'overdue':items.where((i)=>i.status=='overdue').length});
    }
    return encoded;
  }
  static QrImage image(ChildProfile child,List<VaccinationItem> items) => QrImage(QrCode.fromData(data:payload(child,items),errorCorrectLevel:QrErrorCorrectLevel.M));
  static Future<Uint8List> png(ChildProfile child,List<VaccinationItem> items,{int size=420}) async {
    final qr=image(child,items); final recorder=ui.PictureRecorder(); final canvas=Canvas(recorder); final cell=size/(qr.moduleCount+8);
    canvas.drawColor(Colors.white,BlendMode.src); final paint=Paint()..color=Colors.black;
    for(var y=0;y<qr.moduleCount;y++){for(var x=0;x<qr.moduleCount;x++){if(qr.isDark(y,x)) canvas.drawRect(Rect.fromLTWH((x+4)*cell,(y+4)*cell,cell,cell),paint);}}
    final picture=recorder.endRecording(); final raster=await picture.toImage(size,size); final bytes=await raster.toByteData(format:ui.ImageByteFormat.png); raster.dispose(); return bytes!.buffer.asUint8List();
  }
  static Future<void> show(BuildContext context,ChildProfile child,List<VaccinationItem> items) async {
    final code=image(child,items);
    await showDialog<void>(context:context,builder:(ctx)=>AlertDialog(title:const Text('QR vaccination card'),content:Column(mainAxisSize:MainAxisSize.min,children:[SizedBox(width:230,height:230,child:CustomPaint(painter:_QrPainter(code))),const SizedBox(height:8),Text('Contains ${child.name}, date of birth, and vaccine names/status dates.',textAlign:TextAlign.center),const SizedBox(height:6),const Text('Only share this code with a trusted care provider.',style:TextStyle(fontWeight:FontWeight.w600),textAlign:TextAlign.center)]),actions:[TextButton(onPressed:()=>Navigator.pop(ctx),child:const Text('Close'))]));
  }
}
class _QrPainter extends CustomPainter { _QrPainter(this.qr); final QrImage qr; @override void paint(Canvas canvas,Size size){canvas.drawColor(Colors.white,BlendMode.src);final cell=size.width/(qr.moduleCount+8);final p=Paint()..color=Colors.black;for(var y=0;y<qr.moduleCount;y++){for(var x=0;x<qr.moduleCount;x++){if(qr.isDark(y,x))canvas.drawRect(Rect.fromLTWH((x+4)*cell,(y+4)*cell,cell,cell),p);}}} @override bool shouldRepaint(covariant _QrPainter old)=>old.qr!=qr; }
