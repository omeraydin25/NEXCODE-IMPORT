import { DASHBOARD_TYPE_GROUP } from 'ee/security_dashboard/constants';
import vulnerabilityReportInit from 'ee/vulnerability_report/vulnerability_report_init';

vulnerabilityReportInit(document.getElementById('js-group-vulnerabilities'), DASHBOARD_TYPE_GROUP);
