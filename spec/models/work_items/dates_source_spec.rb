# frozen_string_literal: true

require 'spec_helper'

RSpec.describe WorkItems::DatesSource, feature_category: :portfolio_management do
  let_it_be(:work_item) { create(:work_item) }

  describe 'associations' do
    it { is_expected.to belong_to(:namespace).inverse_of(:work_items_dates_source) }
    it { is_expected.to belong_to(:work_item).with_foreign_key('issue_id').inverse_of(:dates_source) }
    it { is_expected.to belong_to(:due_date_sourcing_work_item).class_name('WorkItem') }
    it { is_expected.to belong_to(:start_date_sourcing_work_item).class_name('WorkItem') }
    it { is_expected.to belong_to(:due_date_sourcing_milestone).class_name('Milestone') }
    it { is_expected.to belong_to(:start_date_sourcing_milestone).class_name('Milestone') }
  end

  it 'ensures to use work_item namespace' do
    date_source = described_class.new(work_item: work_item)

    expect(date_source).to be_valid

    expect(date_source.namespace).to eq(work_item.namespace)
  end

  describe 'before_save' do
    describe 'set_fixed_start_date' do
      context 'when start date is fixed' do
        it 'sets start_date to match fixed_start_date' do
          date_source =
            described_class.new(work_item: work_item, start_date_fixed: 1.day.ago, start_date_is_fixed: true)

          expect { date_source.save! }.to change { date_source.start_date }.from(nil).to(date_source.start_date_fixed)
        end
      end

      context 'when start date is not fixed' do
        it 'does not update start_date' do
          date_source =
            described_class.new(work_item: work_item, start_date_fixed: 1.day.ago, start_date_is_fixed: false)

          expect { date_source.save! }.to not_change { date_source.start_date }
        end
      end
    end

    describe 'set_fixed_due_date' do
      context 'when due date is fixed' do
        it 'sets due_date to match fixed_due_date' do
          date_source = described_class.new(work_item: work_item, due_date_fixed: 1.day.ago, due_date_is_fixed: true)

          expect { date_source.save! }.to change { date_source.due_date }.from(nil).to(date_source.due_date_fixed)
        end
      end

      context 'when start date is not fixed' do
        it 'does not update start_date' do
          date_source = described_class.new(work_item: work_item, due_date_fixed: 1.day.ago, due_date_is_fixed: false)

          expect { date_source.save! }.to not_change { date_source.due_date }
        end
      end
    end
  end

  describe 'validation' do
    %i[start_date start_date_fixed due_date due_date_fixed].each do |field|
      context 'for new records' do
        it "validates #{field} minimum value" do
          dates_source = build(:work_items_dates_source, field => WorkItems::DatesSource::MIN_DATE_LIMIT - 1.day)

          expect(dates_source).not_to be_valid
          expect(dates_source.errors[field]).to include('must be greater than or equal to 1000-01-01')
        end

        it "validates #{field} maximum value" do
          dates_source = build(:work_items_dates_source, field => WorkItems::DatesSource::MAX_DATE_LIMIT + 1.day)

          expect(dates_source).not_to be_valid
          expect(dates_source.errors[field]).to include('must be less than or equal to 9999-12-31')
        end
      end

      context 'for existing records' do
        it "validates #{field} only if it was updated", :aggregate_failures do
          dates_source = build(
            :work_items_dates_source,
            work_item: work_item,
            namespace: work_item.namespace,
            field => WorkItems::DatesSource::MAX_DATE_LIMIT + 1.day
          )
          dates_source.save!(validate: false)

          expect(dates_source).to be_valid

          dates_source[field] += 1.day
          expect(dates_source).not_to be_valid
          expect(dates_source.errors[field]).to include('must be less than or equal to 9999-12-31')
        end
      end
    end
  end

  context 'on database triggers' do
    let_it_be_with_reload(:work_item) { create(:work_item) }

    let(:issue_row) { Issue.where(id: work_item.id) }
    let(:source_start_date) { Date.new(2026, 12, 8) }
    let(:source_due_date) { Date.new(2026, 12, 15) }

    context 'on create' do
      it 'does not rewrite the issue when its dates already match' do
        work_item.update_columns(due_date: source_due_date)

        expect { described_class.create!(work_item: work_item, due_date: source_due_date) }
          .not_to change { issue_row.pick(Arel.sql('ctid::text')) }
      end

      it 'ensures to keep the issues table start_date and due_date columns updated' do
        date_source = described_class.new(
          work_item: work_item,
          start_date: 1.day.ago,
          due_date: 1.day.from_now
        )

        expect { date_source.save! }
          .to change { work_item.reload.start_date }.from(nil).to(date_source.start_date)
          .and change { work_item.reload.due_date }.from(nil).to(date_source.due_date)
      end
    end

    context 'on update' do
      let(:dates_source) do
        described_class.create!(work_item: work_item, start_date: source_start_date, due_date: source_due_date)
      end

      it 'does not rewrite the issue when its dates still match' do
        dates_source.update!(start_date: nil)

        expect { dates_source.update_columns(due_date: source_due_date) }
          .not_to change { issue_row.pick(Arel.sql('ctid::text')) }
      end

      it 'keeps the other date when changing or clearing either date', :aggregate_failures do
        later_start_date = source_start_date + 1.day
        later_due_date = source_due_date + 2.days

        dates_source.update!(start_date: later_start_date)
        expect(issue_row.pick(:start_date, :due_date)).to eq([later_start_date, source_due_date])

        dates_source.update!(due_date: later_due_date)
        expect(issue_row.pick(:start_date, :due_date)).to eq([later_start_date, later_due_date])

        dates_source.update!(start_date: nil)
        expect(issue_row.pick(:start_date, :due_date)).to eq([nil, later_due_date])

        dates_source.update!(due_date: nil)
        expect(issue_row.pick(:start_date, :due_date)).to eq([nil, nil])
      end

      it 'resynchronizes issue dates when the dates source is written with the same value' do
        source = dates_source
        work_item.update_columns(start_date: nil, due_date: nil)

        expect { source.update_columns(start_date: source_start_date) }
          .to change { issue_row.pick(:start_date, :due_date) }
          .from([nil, nil]).to([source_start_date, source_due_date])
      end

      it 'ensures to keep the issues table start_date and due_date columns updated' do
        start_date = 2.days.ago.to_date
        due_date = 2.days.from_now.to_date

        date_source = described_class.create!(
          work_item: work_item,
          start_date: start_date - 1.day,
          due_date: due_date + 1.day
        )

        expect { date_source.update!(start_date: start_date, due_date: due_date) }
          .to change { work_item.reload.start_date }.to(start_date)
          .and change { work_item.reload.due_date }.to(due_date)
      end
    end
  end
end
