import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:doctor_management_app/features/ai_tools/core/ai_tool.dart';
import 'package:doctor_management_app/features/ai_tools/core/ai_tool_registry.dart';
import 'package:doctor_management_app/features/ai_tools/tools/workflow_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/records_admin_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/advisor_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/appointment_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/billing_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/clinical_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/core_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/dental_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/expense_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/file_admin_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/file_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/inventory_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/messaging_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/patient_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/queue_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/task_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/team_admin_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/team_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/campaign_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/homeopathy_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/hours_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/referrer_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/settings_tools.dart';
import 'package:doctor_management_app/features/ai_tools/tools/therapy_tools.dart';

/// Every tool, in one list. Spec: docs/ai_tool_registry.md.
List<AiTool> allAiTools() => [
  ...coreTools(),
  ...patientTools(),
  ...appointmentTools(),
  ...queueTools(),
  ...dentalTools(),
  ...clinicalTools(),
  ...billingTools(),
  ...inventoryTools(),
  ...taskTools(),
  ...fileTools(),
  ...messagingTools(),
  ...teamTools(),
  ...expenseTools(),
  ...fileAdminTools(),
  ...teamAdminTools(),
  ...advisorTools(),
  ...campaignTools(),
  ...homeopathyTools(),
  ...hoursTools(),
  ...referrerTools(),
  ...settingsTools(),
  ...therapyTools(),
  ...workflowTools(),
  ...recordsAdminTools(),
];

final aiToolRegistryProvider = Provider<AiToolRegistry>(
  (ref) => AiToolRegistry(allAiTools()),
);
