import { scannerWizard } from 'ee/security_configuration/components/enable_scanners_wizard/scanner_wizard';
import { mockScanner, mockScanner2 } from '../scan_profiles/mock_data';

describe('scannerWizard', () => {
  describe('attach mode project counts', () => {
    const otherSecretProfile = {
      ...mockScanner,
      id: 'gid://gitlab/Security::ScanProfile/3',
      projectCountInNamespace: 4,
    };
    const otherSastProfile = {
      ...mockScanner2,
      id: 'gid://gitlab/Security::ScanProfile/4',
      projectCountInNamespace: 6,
    };

    const buildCounts = ({
      securityPostureCounters = { total: 10 },
      analyzerStatuses = [
        { analyzerType: 'SECRET_DETECTION_PIPELINE_BASED', notConfigured: 3 },
        { analyzerType: 'SAST', notConfigured: 5 },
      ],
      availableScanners = [
        { ...mockScanner, projectCountInNamespace: 1 },
        otherSecretProfile,
        mockScanner2,
        otherSastProfile,
      ],
    } = {}) =>
      scannerWizard.buildAttachModeProjectCounts({
        securityPostureCounters,
        analyzerStatuses,
        availableScanners,
        selectedProfiles: [mockScanner, mockScanner2],
      });

    it("return each scanner's count per mode", () => {
      expect(buildCounts()).toEqual({
        SET: [
          { label: 'SD', count: 10, isEstimate: false },
          { label: 'SAST', count: 10, isEstimate: false },
        ],
        FILL_SCAN_GAPS: [
          { label: 'SD', count: 3, isEstimate: true },
          { label: 'SAST', count: 5, isEstimate: true },
        ],
        REPLACE: [
          { label: 'SD', count: 4, isEstimate: false },
          { label: 'SAST', count: 6, isEstimate: false },
        ],
      });
    });

    it('return null for a count whose source is missing', () => {
      const counts = buildCounts({
        securityPostureCounters: {},
        analyzerStatuses: [{ analyzerType: 'SAST', notConfigured: 5 }],
        availableScanners: [mockScanner, otherSecretProfile, mockScanner2, otherSastProfile],
      });

      expect(counts.SET.map(({ count }) => count)).toEqual([null, null]);
      expect(counts.FILL_SCAN_GAPS.map(({ count }) => count)).toEqual([null, 5]);
      expect(counts.REPLACE.map(({ count }) => count)).toEqual([4, 6]);
    });

    it('read Secret Detection gaps from pipeline status', () => {
      const counts = buildCounts({
        analyzerStatuses: [
          { analyzerType: 'SECRET_DETECTION', notConfigured: 3 },
          { analyzerType: 'SECRET_DETECTION_PIPELINE_BASED', notConfigured: 7 },
          { analyzerType: 'SAST', notConfigured: 5 },
        ],
      });

      expect(counts.FILL_SCAN_GAPS.map(({ count }) => count)).toEqual([7, 5]);
    });

    it('return the total for a missing pipeline row', () => {
      const counts = buildCounts({ analyzerStatuses: [] });

      expect(counts.FILL_SCAN_GAPS.map(({ count }) => count)).toEqual([10, null]);
    });

    it('return null for Replace on an unknown count', () => {
      const counts = buildCounts({
        availableScanners: [mockScanner, { ...otherSecretProfile, projectCountInNamespace: null }],
      });

      expect(counts.REPLACE.map(({ count }) => count)).toEqual([null, 0]);
    });
  });
});
