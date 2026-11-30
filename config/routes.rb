Rails.application.routes.draw do
  namespace :api do
    namespace :v1 do
      get "me", to: "me#show"
      resources :accounts, only: %i[index show create update destroy] do
        resources :imports, only: %i[create] # I2
      end
      # DM-3 (category budgets)
      put "category_budgets", to: "category_budgets#replace_month"
      resources :category_budgets, only: %i[index update], param: :category_slug do
        get :context, on: :member
      end
      # ON1 (onboarding interview)
      get "onboarding", to: "onboarding#show"
      put "onboarding/answers", to: "onboarding#answers"
      post "onboarding/follow_ups", to: "onboarding#follow_ups" # ON2
      # AS1/AS2 (coach Q&A): one question, answered with read-only tools (D-036)
      post "coach/messages", to: "coach#messages"
      # PL1 (plan drafting): the coach's draft plan
      get "plan_proposals/current", to: "plan_proposals#current"
      resources :plan_proposals, only: %i[create update] do
        post :approve, on: :member # PL2 (plan approval)
      end
      # W1 (Home outlook)
      get "outlook/week", to: "outlook#week"
      # AN2 (spending analytics)
      get "analytics/summary", to: "analytics#summary"
      get "analytics/budget_vs_actual", to: "analytics#budget_vs_actual"
      # OB1 (bills)
      resources :obligations, only: %i[index show create update] do
        get :due, on: :collection
        member do
          post :archive
          post "payments", action: :pay
          delete "payments/:due_on", action: :unpay, as: :payment
        end
      end
      # G1 (goals)
      resources :goals, only: %i[index show create update] do
        member do
          post "contributions", action: :contribute
          delete "contributions/:contribution_id", action: :uncontribute, as: :contribution
        end
      end
      # C2b: undo a category correction
      resources :category_corrections, only: [] do
        post :undo, on: :member
      end
      # TR1 (transfer matching)
      resources :transfer_links, only: %i[index destroy] do
        member do
          post :confirm
          post :reject
        end
      end
      resources :transactions, only: %i[index update destroy] do # I2
        post :categorize, on: :collection # S4-min / AI2
        get :review_groups, on: :collection # C2b
        get :correction_preview, on: :member # client #22 ("by coach" Change category)
      end

      resources :entries do
        collection do
          get "entries_by_budget_with_default_categories"
        end
      end
      resources :tags do
        collection do
          get 'default_tags'
        end
      end
      resources :budgets
      resources :users do
        collection do
          get 'show_by_email'
        end
      end
      resources :categories do
        collection do
          get 'default'
        end
      end
    end
  end
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Defines the root path route ("/")
  # root "posts#index"
end
