import 'package:aura_mobile/domain.dart';
import 'package:aura_mobile/services/safe_haven_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('parses police and hospitals from Overpass, nodes and ways', () {
    const body = '''
{"elements":[
  {"type":"node","id":1,"lat":9.07,"lon":7.48,
   "tags":{"amenity":"police","name":"Wuse Police Division","phone":"+2348000000000"}},
  {"type":"way","id":2,"center":{"lat":9.08,"lon":7.49},
   "tags":{"amenity":"hospital","emergency":"yes"}},
  {"type":"node","id":3,"tags":{"amenity":"clinic"}}
]}''';
    final havens = SafeHavenService.parseOverpass(body);

    expect(havens, hasLength(2)); // element without coordinates is skipped
    expect(havens[0].type, SafeHavenType.police);
    expect(havens[0].name, 'Wuse Police Division');
    expect(havens[0].phone, '+2348000000000');
    expect(havens[1].type, SafeHavenType.hospital);
    expect(havens[1].name, 'Hospital'); // unnamed gets a plain label
    expect(havens[1].latitude, 9.08);
    expect(havens[1].isOpen24Hours, isTrue);
    expect(havens[1].phone, '112');
  });
}
