require "application_system_test_case"

# Not part of the pull request: captures the screenshots the reviewers asked
# for (desktop and phone, light and dark).
class CarryOverspendScreenshotsTest < ApplicationSystemTestCase
  include EntriesTestHelper

  OUT = Rails.root.join("tmp", "pr_screenshots")
  SIZES = { "desktop" => [ 1400, 1000 ], "phone" => [ 390, 844 ] }.freeze

  setup do
    FileUtils.mkdir_p(OUT)
    @user = users(:family_admin)
    @family = @user.family
    @category = @family.categories.create!(name: "Dining Out", color: "#E99537")
    @account = @family.accounts.create!(
      accountable: Depository.new, name: "Joint Checking", currency: "USD",
      balance: 10_000, status: "active", owner: nil
    )

    last = budget_for(1.month.ago)
    allocate(last, 100)
    spend(150, budget: last)

    current = budget_for(Date.current)
    allocate(current, 100)
    spend(20, budget: current)

    Budget::RolloverCalculator.new(family: @family, user: nil).recompute!
    @budget = current
    @budget_category = current.budget_categories.find_by!(category: @category)
    File.write(OUT.join("state.txt"), <<~TXT)
      last month rolled_over_amount: #{last.budget_categories.find_by!(category: @category)[:rolled_over_amount]}
      this month rolled_over_amount: #{@budget_category.reload[:rolled_over_amount]}
      this month available_to_spend: #{@budget_category.available_to_spend}
    TXT
  end

  teardown do
    page.driver.browser.manage.window.resize_to(1400, 1400)
  end

  test "capture" do
    %w[light dark].each do |theme|
      @user.update!(theme: theme)
      sign_in @user
      SIZES.each do |size, (w, h)|
        page.driver.browser.manage.window.resize_to(w, h)
        shoot("#{size}-#{theme}-1-budget", budget_path(@budget, owner: "household")) do
          card = first(:xpath, "//*[normalize-space(text())='Dining Out']", minimum: 0)
          card&.scroll_to(card, align: :center) rescue nil
        end
        shoot("#{size}-#{theme}-1b-budget-top", budget_path(@budget, owner: "household"))
        shoot("#{size}-#{theme}-2-category", budget_budget_category_path(@budget, @budget_category, owner: "household"))
        shoot("#{size}-#{theme}-3-allocations", budget_budget_categories_path(@budget, owner: "household")) do
          File.write(OUT.join("#{size}-#{theme}-3-allocations-overflow.txt"),
                     page.evaluate_script("document.documentElement.scrollWidth + ' / ' + document.documentElement.clientWidth"))
        end
      end
      Capybara.reset_sessions!
    end
  end

  private
    def shoot(name, path)
      visit path
      sleep 1.5
      yield if block_given?
      sleep 0.5
      page.save_screenshot(OUT.join("#{name}.png").to_s)
      File.write(OUT.join("#{name}.txt"), "#{page.current_url}\n\n#{page.text}")
    rescue => e
      File.write(OUT.join("#{name}.error.txt"), "#{e.class}: #{e.message}\n#{e.backtrace&.first(15)&.join("\n")}")
    end

    def budget_for(date)
      Budget.find_or_bootstrap(@family, start_date: date, user: nil).tap do |budget|
        budget.update!(budgeted_spending: 5_000, expected_income: 7_000)
      end
    end

    def allocate(budget, amount)
      budget.budget_categories.find_by!(category: @category)
            .update!(budgeted_spending: amount, rollover_enabled: true, carry_overspend: true)
    end

    def spend(amount, budget:)
      create_transaction(account: @account, date: budget.start_date + 2.days, amount: amount, category: @category, name: "Restaurant")
    end
end
