import 'package:integration_test/integration_test.dart';

import '../test/pdf_import_test.dart' as suite;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  suite.main();
}
