# frozen_string_literal: true

Rails.application.routes.draw do
  get "/" => "pages#home"
  get "/up" => "pages#home"
  get "/view" => "pages#view"
  get "/ws" => "pages#socket"
  get "/shop" => "shop#index"
  get "/shop/help" => "shop#help"
  get "/legal" => "legal#index"
  get "/other" => "other#index"
  get "/redirect" => "redirect#index"
  get "/silent" => "silent#index"
  get "/broken" => "broken#index"
  get "/eu" => "eu#index"
  get "/au" => "au#index"
  get "/strict" => "strict#index"
  get "/api" => "api#index"
  get "/late-rule" => "late_rule#index"
  get "/first-rule" => "first_rule#index"
end
