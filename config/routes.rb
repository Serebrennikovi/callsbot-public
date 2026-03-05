Rails.application.routes.draw do
  # Define your application routes per the DSL in https://guides.rubyonrails.org/routing.html

  # Health check - PostgreSQL + Redis + LiveKit connectivity
  get "/health", to: "health#show"

  # Telegram webhook (S02)
  post "/telegram/webhook", to: "telegram_webhooks#create"

  # Client-side error logging
  post "/logs", to: "logs#create"

  # Rooms - video call rooms (HTML)
  resources :rooms, only: %i[new create show], param: :room_name

  # API endpoints (JSON)
  namespace :api do
    resources :summaries, only: [ :create ]

    resources :rooms, only: [ :destroy ], param: :room_name do
      member do
        get :info
        post :token
      end
    end
  end

  # Reveal health status on /up that returns 200 if the app boots with no exceptions, otherwise 500.
  # Can be used by load balancers and uptime monitors to verify that the app is live.
  get "up" => "rails/health#show", as: :rails_health_check

  # Render dynamic PWA files from app/views/pwa/*
  get "service-worker" => "rails/pwa#service_worker", as: :pwa_service_worker
  get "manifest" => "rails/pwa#manifest", as: :pwa_manifest

  # Defines the root path route ("/")
  root "rooms#new"
end
