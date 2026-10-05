import 'package:child_vaccination_tracker/data/models/models.dart';
import 'package:child_vaccination_tracker/features/vaccination/vaccination_qr.dart';
import 'package:flutter_test/flutter_test.dart';

void main(){
  test('privacy-labeled QR payload encodes child schedule and status dates',(){
    const child=ChildProfile(id:'child-id',parentId:'parent',name:'Asha',dob:'2024-01-05',gender:'female');
    const vaccine=VaccinationItem(recordId:'r',childId:'child-id',vaccineId:'bcg',scheduleId:'uip',name:'BCG',disease:'TB',protects:'',notes:'',ageLabel:'Birth',dueDate:'2024-01-05',status:'completed',isOptional:false,givenDate:'2024-01-06');
    final payload=VaccinationQrCard.payload(child,[vaccine]);
    expect(payload,contains('Asha'));expect(payload,contains('BCG'));expect(payload,contains('2024-01-06'));
    expect(()=>VaccinationQrCard.image(child,[vaccine]),returnsNormally);
  });
}
