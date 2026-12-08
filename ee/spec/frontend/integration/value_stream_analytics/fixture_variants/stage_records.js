import stageRecords from 'test_fixtures/analytics/value_stream_analytics/integration/stage_records.json';
import stageRecordsWithEvent from 'test_fixtures/analytics/value_stream_analytics/integration/stage_records_with_event.json';
import { defineRestFixtureVariants } from 'ee_jest/integration/core/fixture_variant_schema';

export default defineRestFixtureVariants({
  query: 'stageRecords',
  variants: {
    BASE: stageRecords,
    WITH_EVENT: stageRecordsWithEvent,
  },
});
