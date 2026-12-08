# frozen_string_literal: true

require "spec_helper"

RSpec.describe Pajamas::ProgressComponent, feature_category: :design_system do
  let(:options) { { value: 33 } }

  before do
    render_inline(described_class.new(**options))
  end

  it "renders an accessible progressbar" do
    expect(page).to have_css(
      ".gl-progress[role='progressbar'][aria-label='#{_('Progress bar')}']" \
        "[aria-valuemin='0'][aria-valuemax='100'][aria-valuenow='33']"
    )
  end

  describe "value" do
    it "scales the bar to the value" do
      expect(page).to have_css ".gl-progress[style='transform: scaleX(0.33);']"
    end

    context "with a negative value" do
      let(:options) { { value: -10 } }

      it "keeps the negative scale, so the track clips the bar like in GlProgressBar" do
        expect(page).to have_css ".gl-progress[style='transform: scaleX(-0.1);']"
      end
    end

    context "with a string value" do
      let(:options) { { value: "12.5" } }

      it "parses the value" do
        expect(page).to have_css ".gl-progress[style='transform: scaleX(0.125);'][aria-valuenow='12.5']"
      end
    end
  end

  describe "max" do
    let(:options) { { value: 30, max: 120 } }

    it "scales the bar relative to max" do
      expect(page).to have_css ".gl-progress[style='transform: scaleX(0.25);'][aria-valuenow='30'][aria-valuemax='120']"
    end

    context "with a max that is not positive" do
      let(:options) { { value: 30, max: 0 } }

      it "falls back to 100" do
        expect(page).to have_css ".gl-progress[style='transform: scaleX(0.3);'][aria-valuemax='100']"
      end
    end
  end

  describe "aria_label" do
    let(:options) { { value: 33, aria_label: "Storage used" } }

    it "sets the accessible label" do
      expect(page).to have_css ".gl-progress[aria-label='Storage used']"
    end
  end

  describe "variant" do
    where(:variant) { [:default, :info, :success, :warning, :danger] }

    with_them do
      let(:options) { { value: 33, variant: variant } }

      it "adds variant class" do
        expect(page).to have_css ".gl-progress.gl-progress-bar-#{variant}"
      end
    end

    context "with the deprecated primary variant" do
      let(:options) { { value: 33, variant: :primary } }

      it "adds the info variant class, like GlProgressBar", :aggregate_failures do
        expect(page).to have_css ".gl-progress.gl-progress-bar-info"
        expect(page).to have_no_css ".gl-progress-bar-primary"
      end
    end

    context "with a string variant" do
      let(:options) { { value: 33, variant: 'success' } }

      it "adds variant class" do
        expect(page).to have_css ".gl-progress.gl-progress-bar-success"
      end
    end

    context "without a variant" do
      it "adds the default variant class" do
        expect(page).to have_css ".gl-progress.gl-progress-bar-default"
      end
    end

    context "with a nil variant" do
      let(:options) { { value: 33, variant: nil } }

      it "adds the default variant class" do
        expect(page).to have_css ".gl-progress.gl-progress-bar-default"
      end
    end

    context "with unknown variant" do
      let(:options) { { value: 33, variant: :nope } }

      it "adds the default variant class" do
        expect(page).to have_css ".gl-progress.gl-progress-bar-default"
      end
    end
  end
end
