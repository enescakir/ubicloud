# frozen_string_literal: true

require_relative "../spec_helper"

RSpec.describe GithubCompletedWorkflowJob do
  let(:job) {
    described_class.new(
      ready_at: Time.utc(2026, 9, 1, 10, 0, 0),
      job_started_at: Time.utc(2026, 9, 1, 10, 0, 20),
      completed_at: Time.utc(2026, 9, 1, 10, 2, 30),
      billed_vm_size: "standard-4",
    )
  }

  describe "#billed_duration" do
    it "returns seconds from when the job started on the runner until the runner completed" do
      expect(job.billed_duration).to eq 130
    end

    it "returns seconds from when the runner was ready if the job started before that" do
      job.job_started_at = Time.utc(2026, 9, 1, 9, 59, 50)
      expect(job.billed_duration).to eq 150
    end
  end

  describe "#billed_minutes" do
    it "rounds the billed duration up to whole minutes" do
      expect(job.billed_minutes).to eq 3

      job.completed_at = Time.utc(2026, 9, 1, 10, 2, 20)
      expect(job.billed_minutes).to eq 2
    end
  end

  describe "#cost" do
    it "uses the billing rate that was active when the job completed" do
      expect(job.cost).to eq 3 * 0.0025

      job.completed_at = Time.utc(2026, 8, 1, 10, 2, 30)
      job.ready_at = job.job_started_at = Time.utc(2026, 8, 1, 10, 0, 0)
      expect(job.cost).to eq 3 * 0.002
    end
  end
end
