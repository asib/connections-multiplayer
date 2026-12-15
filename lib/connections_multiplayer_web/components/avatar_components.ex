defmodule ConnectionsMultiplayerWeb.AvatarComponents do
  @moduledoc """
  The avatars that stand for a game's players.
  """

  use ConnectionsMultiplayerWeb, :html

  @doc """
  Renders an online player's avatar as an item in the game's list of online
  users. The avatar carries a microphone badge while the player is in voice
  chat, and a green ring while the player speaks.
  """
  attr :id, :string, required: true, doc: "the list item's DOM id"
  attr :player, :string, required: true, doc: "the player's avatar id, such as `Duck-1234`"
  attr :colour, :string, required: true, doc: "the Tailwind class of the player's colour"
  attr :you, :boolean, default: false, doc: "whether the player is the one viewing the page"

  attr :voice_chat_players, :map,
    required: true,
    doc:
      "the players in the game's voice chat, as `ConnectionsMultiplayerWeb.VoiceChatPlayers` keeps them"

  def online_user(assigns) do
    assigns =
      assign(assigns,
        in_voice_chat: Map.has_key?(assigns.voice_chat_players, assigns.player),
        speaking: assigns.voice_chat_players[assigns.player] == true
      )

    ~H"""
    <li
      id={@id}
      class="group relative size-12 sm:size-[4rem] mr-2"
      phx-hook="Avatar"
      data-avatar-id={@player}
      data-speaking={@speaking}
    >
      <div class={[
        "w-full rounded-full transition-shadow duration-150",
        @colour,
        "group-data-[speaking]:ring-[3px] group-data-[speaking]:ring-green-600 group-data-[speaking]:ring-offset-1"
      ]}>
        <%!-- Screen readers ignore a list item's own label, so the image's
        text says whether the player is in voice chat or speaking. --%>
        <img
          src={"/images/avatars/#{avatar_name(@player)}.png"}
          alt={label(@player, @in_voice_chat, @speaking)}
          class="p-3 sm:p-4 w-full"
        />
      </div>
      <span
        :if={@in_voice_chat}
        aria-hidden="true"
        class="absolute -bottom-0.5 -right-0.5 flex size-5 sm:size-6 items-center justify-center rounded-full bg-white text-zinc-700 ring-1 ring-zinc-300"
      >
        <.icon name="hero-microphone-micro" class="size-3 sm:size-3.5" />
      </span>
      <.tooltip
        id={"#{@id}-tooltip"}
        class={[
          "w-max px-4 py-2 font-medium text-black bg-card border-2 rounded-md",
          border_colour_from_bg_colour(@colour)
        ]}
      >
        Anonymous {avatar_name(@player)} {if(@you, do: "(You)")}
        <span :if={@in_voice_chat} class="block text-sm font-normal">In voice chat</span>
      </.tooltip>
    </li>
    """
  end

  @doc """
  Renders a player's avatar small, for lists that also say in words what the
  avatars show. Screen readers skip it.
  """
  attr :player, :string, required: true, doc: "the player's avatar id, such as `Duck-1234`"
  attr :colour, :string, required: true, doc: "the Tailwind class of the player's colour"
  attr :class, :any, default: nil, doc: "classes for the avatar's size and ring"

  def small_avatar(assigns) do
    ~H"""
    <span aria-hidden="true" class={["block rounded-full", @colour, @class]}>
      <img src={"/images/avatars/#{avatar_name(@player)}.png"} alt="" class="w-full p-1.5" />
    </span>
    """
  end

  defp label(player, in_voice_chat, speaking) do
    status =
      cond do
        speaking -> ", speaking"
        in_voice_chat -> ", in voice chat"
        true -> ""
      end

    "Anonymous #{avatar_name(player)}#{status}"
  end

  @doc """
  Returns the animal in the avatar id `id`, such as `Duck` for `Duck-1234`.

  `ConnectionsMultiplayerWeb.GameChannel` turns away avatar ids of any other
  form. Should one get through, `avatar_name/1` returns everything before
  the id's first hyphen, rather than crashing every page that shows the
  player.
  """
  def avatar_name(nil), do: nil
  def avatar_name(""), do: nil

  def avatar_name(id) do
    id |> String.split("-", parts: 2) |> hd()
  end

  @doc """
  Returns the Tailwind border class of the same colour as the background
  class `colour`.
  """
  def border_colour_from_bg_colour(nil), do: nil

  def border_colour_from_bg_colour(colour) do
    String.replace_prefix(colour, "bg-", "border-")
  end
end
