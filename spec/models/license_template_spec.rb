# frozen_string_literal: true

require 'spec_helper'

RSpec.describe LicenseTemplate do
  describe '#content' do
    it 'calls a proc exactly once if provided' do
      content_proc = -> { 'bar' }
      expect(content_proc).to receive(:call).once.and_call_original

      lazy = build_template(content_proc)

      expect(lazy.content).to eq('bar')

      # Subsequent calls should not call proc again
      expect(lazy.content).to eq('bar')
    end

    it 'returns a string if provided' do
      lazy = build_template('bar')

      expect(lazy.content).to eq('bar')
    end
  end

  describe '#resolve!' do
    let(:content) do
      <<~TEXT
      Pretend License

      [project]

      Copyright (c) [year] [fullname]
      TEXT
    end

    let(:expected) do
      <<~TEXT
      Pretend License

      Foo Project

      Copyright (c) 1985 Nick Thomas
      TEXT
    end

    let(:template) { build_template(content) }

    it 'updates placeholders in a copy of the template content' do
      expect(template.content.object_id).to eq(content.object_id)

      template.resolve!(project_name: "Foo Project", fullname: "Nick Thomas", year: "1985")

      expect(template.content).to eq(expected)
      expect(template.content.object_id).not_to eq(content.object_id)
    end

    it 'leaves the year placeholder unchanged when year is blank' do
      template.resolve!(project_name: 'Foo Project', fullname: 'Nick Thomas', year: nil)

      expect(template.content).to include('[year]')
      expect(template.content).to include('Foo Project')
      expect(template.content).to include('Nick Thomas')
    end

    context 'when the terms end with "END OF TERMS AND CONDITIONS"' do
      let(:content) do
        <<~TEXT
          Copyright (C) <year>  <name of author>

             END OF TERMS AND CONDITIONS

          Copyright (C) <year>  <name of author>
        TEXT
      end

      it 'fills placeholders before the marker only' do
        template.resolve!(fullname: 'Nick Thomas', year: '1985')

        expect(template.content).to eq(<<~TEXT)
          Copyright (C) 1985  Nick Thomas

             END OF TERMS AND CONDITIONS

          Copyright (C) <year>  <name of author>
        TEXT
      end
    end

    %w[gpl-3.0 gpl-2.0 agpl-3.0 lgpl-2.1 apache-2.0 ecl-2.0].each do |key|
      it "leaves appendix placeholders intact in the #{key} template" do
        template = LicenseTemplateFinder.new(nil, name: key).execute

        original = template.content.dup
        template.resolve!(project_name: 'Foo Project', fullname: 'Nick Thomas', year: '1985')

        expect(template.content).to eq(original)
      end
    end
  end

  def build_template(content)
    described_class.new(key: 'foo', name: 'foo', project: nil, category: :Other, content: content)
  end
end
