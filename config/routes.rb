Rails.application.routes.draw do
  root "dashboard#index"

  resources :work_items, only: [:index, :show, :new, :create] do
    post :retry, on: :member, action: :retry_job
  end
end
